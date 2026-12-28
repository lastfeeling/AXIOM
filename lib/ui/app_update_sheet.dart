import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../app/theme.dart';
import '../core/adapter/singbox_adapter.dart';
import '../core/constants/app_version.dart';
import '../core/l10n/app_i18n.dart';
import '../core/update/app_update_service.dart';
import '../core/utils/formatters.dart';
import '../models/telemetry.dart';
import 'adaptive_modal.dart';

/// Displays AXIOM's update prompt modal (`Update Now` / `Ignore This Version`)
/// with live in-app APK download progress and native Android installer launch.
Future<void> showAppUpdateModal(
  BuildContext context,
  AppUpdateInfo info,
) {
  return showAdaptiveModal<void>(
    context: context,
    desktopMaxWidth: 420,
    builder: (_) => _AppUpdateModalBody(info: info),
  );
}

class _AppUpdateModalBody extends ConsumerStatefulWidget {
  const _AppUpdateModalBody({required this.info});

  final AppUpdateInfo info;

  @override
  ConsumerState<_AppUpdateModalBody> createState() =>
      _AppUpdateModalBodyState();
}

class _AppUpdateModalBodyState extends ConsumerState<_AppUpdateModalBody> {
  bool _downloading = false;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _statusMessage;
  bool _isError = false;
  File? _downloadedPkg;
  String? _expectedSha256;
  late final bool _preferSetup = AppUpdateService.isWindowsSetupInstall();

  String _formatNotes(String raw) {
    final lines = raw
        .split('\n')
        .map((l) => l.trim())
        .where(
          (l) =>
              l.isNotEmpty &&
              !l.startsWith('## AXIOM') &&
              !l.startsWith('### Packages') &&
              !l.startsWith('- **Windows') &&
              !l.startsWith('- **Android') &&
              !l.startsWith('- **Checksums'),
        )
        .map(
          (l) => l
              .replaceAll(RegExp(r'^#+\s*'), '')
              .replaceAll('**', '')
              .replaceAll('`', ''),
        )
        .toList();
    if (lines.isEmpty) {
      return trArgs('AXIOM v{ver} is ready to install.', {
        'ver': widget.info.version,
      });
    }
    return lines.take(10).join('\n');
  }

  Future<void> _startUpdate() async {
    if (_downloading) return;
    final info = widget.info;
    final isWin = Platform.isWindows;
    final resolved = info.resolvePlatformAsset(
      isWindows: isWin,
      preferSetup: _preferSetup,
    );

    if ((!Platform.isAndroid && !isWin) ||
        resolved.url == null ||
        resolved.url!.isEmpty) {
      if (Platform.isAndroid) {
        await SingBoxCoreAdapter.openAndroidExternalUrl(info.releasePageUrl);
      } else if (isWin) {
        await Process.start(
          'cmd.exe',
          ['/c', 'start', '', info.releasePageUrl],
          mode: ProcessStartMode.detached,
        );
      }
      if (mounted) Navigator.of(context).pop();
      return;
    }

    final ui = ref.read(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final proxyPort = ui.connectionState == VpnConnectionState.connected
        ? ui.data.settings.mixedPort
        : null;

    setState(() {
      _downloading = true;
      _isError = false;
      _statusMessage = tr('Downloading update...');
      _totalBytes = resolved.sizeBytes;
    });

    try {
      final pkg = _downloadedPkg != null && await _downloadedPkg!.exists()
          ? _downloadedPkg!
          : await AppUpdateService.downloadReleaseAsset(
              downloadUrl: resolved.url!,
              fileName: resolved.fileName ??
                  (isWin
                      ? 'AXIOM-${info.tagName}-windows.zip'
                      : 'AXIOM-${info.tagName}.apk'),
              expectedSizeBytes: resolved.sizeBytes,
              localProxyPort: proxyPort,
              onProgress: (received, total) {
                if (!mounted) return;
                setState(() {
                  _receivedBytes = received;
                  if (total > 0) _totalBytes = total;
                });
              },
            );
      _downloadedPkg = pkg;

      if (!mounted) return;
      setState(() {
        _statusMessage = tr('Verifying package...');
      });

      _expectedSha256 ??= await AppUpdateService.fetchExpectedSha256(
        info,
        assetFileName: resolved.fileName,
        localProxyPort: proxyPort,
      );

      if (isWin) {
        await AppUpdateService.stageAndSpawnWindowsUpdater(
          packageFile: pkg,
          isSetupExe: resolved.isSetupExe,
          version: info.version,
          expectedSha256: _expectedSha256,
        );
        if (mounted) Navigator.of(context).pop();
        await notifier.exitWindowsAppCleanly();
        return;
      }

      final installRes = await SingBoxCoreAdapter.installAndroidApk(
        filePath: pkg.path,
        expectedSha256: _expectedSha256,
      );

      if (!mounted) return;
      if (installRes.ok) {
        Navigator.of(context).pop();
        return;
      }
      if (installRes.needsPermission) {
        setState(() {
          _downloading = false;
          _isError = false;
          _statusMessage =
              tr('Allow install permission, then tap Update Now again');
        });
        return;
      }
      setState(() {
        _downloading = false;
        _isError = true;
        _statusMessage = installRes.message ?? tr('Install failed');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _isError = true;
        _statusMessage = trArgs('Download failed: {err}', {
          'err': e
              .toString()
              .replaceFirst(RegExp(r'^[A-Za-z]*Exception:\s*'), '')
              .replaceFirst(RegExp(r'^[A-Za-z]*Error:\s*'), ''),
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceChipBg = (isDark
            ? MifanSurfaceLevel.block
            : MifanSurfaceLevel.card)
        .colorOf(scheme);
    final notifier = ref.read(appStateProvider.notifier);
    final info = widget.info;
    final resolved = info.resolvePlatformAsset(
      isWindows: Platform.isWindows,
      preferSetup: _preferSetup,
    );
    final assetSize = resolved.sizeBytes;
    final total = _totalBytes > 0 ? _totalBytes : assetSize;
    final progress = (total > 0 && _receivedBytes > 0)
        ? (_receivedBytes / total).clamp(0.0, 1.0)
        : null;
    final pct = progress != null ? (progress * 100).round() : null;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.system_update_rounded,
                  size: 22,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr('New Version'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Close'),
                  visualDensity: VisualDensity.compact,
                  onPressed: _downloading
                      ? null
                      : () {
                          notifier.dismissUpdatePrompt();
                          Navigator.of(context).pop();
                        },
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'v$kAxiomVersion → v${info.version}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (assetSize > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: surfaceChipBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      formatBytes(assetSize),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              constraints: const BoxConstraints(maxHeight: 190),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: surfaceChipBg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SingleChildScrollView(
                child: Text(
                  _formatNotes(info.releaseNotes),
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.48,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            if (_downloading || _statusMessage != null) ...[
              const SizedBox(height: 12),
              if (_downloading) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 5,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _statusMessage ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: _isError
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (_downloading && total > 0 && _receivedBytes > 0) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${formatBytes(_receivedBytes)} / ${formatBytes(total)}${pct != null ? ' · $pct%' : ''}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _downloading
                      ? null
                      : () async {
                          await notifier.ignoreUpdateVersion(info.version);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                  child: Text(tr('Ignore This Version')),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _downloading ? null : _startUpdate,
                  child: Text(
                    _downloading ? tr('Downloading') : tr('Update Now'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
