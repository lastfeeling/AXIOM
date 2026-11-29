import 'dart:convert';
import 'dart:io';

import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';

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
      name: '默认分组',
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
      groups.add(const SubscriptionGroup(id: 'default', name: '默认分组'));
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

/// Cross-platform atomic JSON repository (zero native DB binary issues across Android/Windows/macOS/iOS).
class AppRepository {
  AppRepository({required Directory storageDir}) : _storageDir = storageDir;

  final Directory _storageDir;

  File get _dataFile =>
      File('${_storageDir.path}${Platform.pathSeparator}mifan_store.json');

  Future<AppDataSnapshot> load() async {
    try {
      if (!await _dataFile.exists()) {
        // Support seamless one-time Android signature migration seed if staged in external app dir
        if (Platform.isAndroid) {
          final seedFile = File(
            '/storage/emulated/0/Android/data/app.mifan.client/files/mifan_migration.json',
          );
          if (await seedFile.exists()) {
            final seedRaw = await seedFile.readAsString();
            if (seedRaw.trim().isNotEmpty) {
              final seedDecoded = jsonDecode(seedRaw);
              if (seedDecoded is Map<String, dynamic>) {
                final migrated = AppDataSnapshot.fromJson(seedDecoded);
                await save(migrated);
                try {
                  await seedFile.delete();
                } catch (_) {}
                return migrated;
              }
            }
          }
        }
        final init = AppDataSnapshot.initial();
        await save(init);
        return init;
      }
      final raw = await _dataFile.readAsString();
      if (raw.trim().isEmpty) return AppDataSnapshot.initial();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AppDataSnapshot.fromJson(decoded);
      }
      return AppDataSnapshot.initial();
    } catch (_) {
      return AppDataSnapshot.initial();
    }
  }

  Future<void> save(AppDataSnapshot snapshot) async {
    if (!await _storageDir.exists()) {
      await _storageDir.create(recursive: true);
    }
    final tmpFile = File('${_dataFile.path}.tmp');
    final encoded = const JsonEncoder.withIndent('  ').convert(snapshot.toJson());
    await tmpFile.writeAsString(encoded, flush: true);
    if (await _dataFile.exists()) {
      await _dataFile.delete();
    }
    await tmpFile.rename(_dataFile.path);
  }

  String exportBackupJson(AppDataSnapshot snapshot) {
    return const JsonEncoder.withIndent('  ').convert(snapshot.toJson());
  }

  AppDataSnapshot parseBackupJson(String jsonText) {
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('备份文件格式无效');
    }
    return AppDataSnapshot.fromJson(decoded);
  }
}
