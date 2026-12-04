import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../app/theme.dart';
import '../models/subscription_group.dart';

/// Picks a local `.yaml` / `.yml` / `.json` / `.txt` / `.conf` profile file via
/// the native OS document picker, previews detected format & node count in a
/// minimalist confirmation dialog, and imports it into a new local group.
Future<void> importLocalProfileWithDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final notifier = ref.read(appStateProvider.notifier);
  final picked = await notifier.pickLocalProfileFile();
  if (picked == null || !context.mounted) return;
  await confirmAndImportLocalProfile(
    context,
    ref,
    fileName: picked.name,
    content: picked.content,
  );
}

/// Shows the confirmation dialog for an already-loaded local profile file
/// (also reusable in widget tests without invoking native OS pickers).
Future<bool> confirmAndImportLocalProfile(
  BuildContext context,
  WidgetRef ref, {
  required String fileName,
  required String content,
}) async {
  final notifier = ref.read(appStateProvider.notifier);
  final preview = await notifier.previewLocalProfileContent(content);
  if (!context.mounted) return false;

  if (preview.nodes.isEmpty && !preview.isFullProfileCapable) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('未能识别有效节点或配置档')),
    );
    return false;
  }

  final initialName = AppStateNotifier.suggestGroupNameFromFileName(fileName);
  final initialMode =
      (preview.nodes.isEmpty && preview.isFullProfileCapable)
          ? ProfileMode.fullProfile
          : ProfileMode.nodeList;

  final formatLabel = switch (preview.rawFormat) {
    RawProfileFormat.clashYaml => 'Clash YAML',
    RawProfileFormat.singBoxJson => 'sing-box JSON',
    RawProfileFormat.none => '节点列表',
  };
  final summaryText = preview.nodes.isNotEmpty
      ? '$formatLabel · ${preview.nodes.length} 个节点'
      : '$formatLabel · 完整配置';

  final confirmed = await showDialog<({String name, ProfileMode mode})>(
    context: context,
    builder: (_) => _LocalProfileImportDialog(
      fileName: fileName,
      summaryText: summaryText,
      initialName: initialName,
      initialMode: initialMode,
      allowModeSwitch:
          preview.isFullProfileCapable && preview.nodes.isNotEmpty,
    ),
  );

  if (confirmed == null || !context.mounted) return false;

  final res = await notifier.importLocalProfileContent(
    content: content,
    fileName: fileName,
    customGroupName: confirmed.name.isEmpty ? null : confirmed.name,
    profileMode: confirmed.mode,
  );
  if (context.mounted) {
    final msg = res.error ??
        (res.importedFullProfile
            ? '已导入「${res.groupName}」（完整配置 · ${res.importedCount} 节点）'
            : '已导入「${res.groupName}」（${res.importedCount} 节点）');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
  return res.error == null;
}

class _LocalProfileImportDialog extends StatefulWidget {
  const _LocalProfileImportDialog({
    required this.fileName,
    required this.summaryText,
    required this.initialName,
    required this.initialMode,
    required this.allowModeSwitch,
  });

  final String fileName;
  final String summaryText;
  final String initialName;
  final ProfileMode initialMode;
  final bool allowModeSwitch;

  @override
  State<_LocalProfileImportDialog> createState() =>
      _LocalProfileImportDialogState();
}

class _LocalProfileImportDialogState extends State<_LocalProfileImportDialog> {
  late final TextEditingController _nameCtrl;
  late ProfileMode _selectedMode;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _selectedMode = widget.initialMode;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.pop(context, (
      name: _nameCtrl.text.trim(),
      mode: _selectedMode,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);
    return AlertDialog(
      title: const Text('导入本地文件'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: blockBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.description_outlined,
                      size: 20,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              widget.summaryText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(labelText: '分组名称'),
              ),
              if (widget.allowModeSwitch) ...[
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ProfileMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ProfileMode.nodeList,
                        label: Text('节点列表'),
                      ),
                      ButtonSegment(
                        value: ProfileMode.fullProfile,
                        label: Text('完整配置'),
                      ),
                    ],
                    selected: {_selectedMode},
                    onSelectionChanged: (s) =>
                        setState(() => _selectedMode = s.first),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('导入'),
        ),
      ],
    );
  }
}
