import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/adapter/singbox_adapter.dart';
import '../../models/routing_config.dart';
import '../../models/telemetry.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

class PerAppProxyScreen extends ConsumerStatefulWidget {
  const PerAppProxyScreen({super.key});

  @override
  ConsumerState<PerAppProxyScreen> createState() => _PerAppProxyScreenState();
}

class _PerAppProxyScreenState extends ConsumerState<PerAppProxyScreen> {
  List<InstalledAppInfo> _apps = const [];
  bool _loading = true;
  bool _showSystemApps = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadApps();
  }

  Future<void> _loadApps() async {
    setState(() => _loading = true);
    try {
      final list = await SingBoxCoreAdapter.queryAndroidInstalledApps(
        includeSystemApps: true,
      );
      if (mounted) {
        setState(() {
          _apps = list;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final perApp = ui.data.routing.perAppConfig;
    final selectedSet = perApp.packages.toSet();

    final filtered = _apps.where((app) {
      if (!_showSystemApps && app.isSystemApp && !selectedSet.contains(app.packageName)) {
        return false;
      }
      if (_query.trim().isEmpty) return true;
      final q = _query.toLowerCase();
      return app.label.toLowerCase().contains(q) ||
          app.packageName.toLowerCase().contains(q);
    }).toList()
      ..sort((a, b) {
        final aSel = selectedSet.contains(a.packageName) ? 0 : 1;
        final bSel = selectedSet.contains(b.packageName) ? 0 : 1;
        if (aSel != bSel) return aSel.compareTo(bSel);
        return a.label.toLowerCase().compareTo(b.label.toLowerCase());
      });

    final liquidGlass = ui.data.settings.liquidGlassEnabled;

    return LiquidGlassBackdrop(
      enabled: liquidGlass,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
        title: const Text('分应用代理 (Per-App)'),
        actions: [
          if (selectedSet.isNotEmpty)
            TextButton(
              onPressed: () => notifier.updateRouting(
                ui.data.routing.copyWith(
                  perAppConfig: perApp.copyWith(packages: const []),
                ),
              ),
              child: const Text('清空已选'),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            child: Column(
              children: [
                SegmentedButton<PerAppProxyMode>(
                  segments: const [
                    ButtonSegment(
                      value: PerAppProxyMode.off,
                      label: Text('关闭'),
                    ),
                    ButtonSegment(
                      value: PerAppProxyMode.allowSelected,
                      label: Text('白名单代理'),
                    ),
                    ButtonSegment(
                      value: PerAppProxyMode.bypassSelected,
                      label: Text('黑名单绕过'),
                    ),
                  ],
                  selected: {perApp.mode},
                  onSelectionChanged: (s) => notifier.updateRouting(
                    ui.data.routing.copyWith(
                      perAppConfig: perApp.copyWith(mode: s.first),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded),
                          hintText: '搜索应用名或包名...',
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('系统应用'),
                      selected: _showSystemApps,
                      onSelected: (v) => setState(() => _showSystemApps = v),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: !Platform.isAndroid
                ? const Center(
                    child: Text('分应用代理列表仅在 Android 手机端读取已安装应用；桌面端请使用分流页面的“桌面进程名 (.exe)”规则'),
                  )
                : _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (context, idx) {
                          final app = filtered[idx];
                          final checked = selectedSet.contains(app.packageName);
                          return CheckboxListTile(
                            value: checked,
                            secondary: app.iconBytes != null
                                ? Image.memory(
                                    app.iconBytes!,
                                    width: 36,
                                    height: 36,
                                  )
                                : const Icon(Icons.android_rounded),
                            title: Text(app.label),
                            subtitle: Text(
                              app.packageName,
                              style: const TextStyle(fontSize: 12),
                            ),
                            onChanged: (v) {
                              final next = {...selectedSet};
                              if (v == true) {
                                next.add(app.packageName);
                              } else {
                                next.remove(app.packageName);
                              }
                              notifier.updateRouting(
                                ui.data.routing.copyWith(
                                  perAppConfig:
                                      perApp.copyWith(packages: next.toList()),
                                ),
                              );
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
      ),
    );
  }
}
