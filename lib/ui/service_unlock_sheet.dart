import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../app/theme.dart';
import '../core/clash_api/service_unlock_prober.dart';
import '../core/l10n/app_i18n.dart';
import '../models/telemetry.dart';
import 'adaptive_modal.dart';
import 'icons/country_flag_icon.dart';
import 'icons/service_brand_icons.dart';

Future<void> showServiceUnlockSheet({
  required BuildContext context,
  bool startInEditMode = false,
}) {
  return showAdaptiveModal<void>(
    context: context,
    desktopMaxWidth: 440,
    builder: (_) => _ServiceUnlockSheet(startInEditMode: startInEditMode),
  );
}

class _ServiceUnlockSheet extends ConsumerStatefulWidget {
  const _ServiceUnlockSheet({required this.startInEditMode});

  final bool startInEditMode;

  @override
  ConsumerState<_ServiceUnlockSheet> createState() =>
      _ServiceUnlockSheetState();
}

class _ServiceUnlockSheetState extends ConsumerState<_ServiceUnlockSheet> {
  late bool _editing;

  @override
  void initState() {
    super.initState();
    _editing = widget.startInEditMode;
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    final selectedKeys = ui.data.settings.unlockCheckServices;
    final selectedServices = UnlockServiceId.resolveSelected(selectedKeys);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final results = ui.unlockResults;
    final isProbing = ui.isProbingUnlocks;
    final exitInfo = ui.exitIp;

    final containerBg = isWide
        ? MifanSurfaceLevel.block.colorOf(scheme)
        : MifanSurfaceLevel.card.colorOf(scheme);
    final tileBg = isWide
        ? MifanSurfaceLevel.block.colorOf(scheme)
        : (isDark
            ? MifanSurfaceLevel.card.colorOf(scheme)
            : MifanSurfaceLevel.card.colorOf(scheme));

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header Row
            Row(
              children: [
                Expanded(
                  child: Text(
                    _editing ? tr('Select Services') : tr('Service Unlock'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (!_editing && isWide && exitInfo != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.11),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (exitInfo.normalizedCountryCode.isNotEmpty) ...[
                          CountryFlagIcon(
                            countryCode: exitInfo.normalizedCountryCode,
                            width: 15,
                            height: 11,
                            borderRadius: 2.2,
                          ),
                          const SizedBox(width: 5),
                        ],
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Text(
                            exitInfo.normalizedCountryCode.isNotEmpty
                                ? '${exitInfo.normalizedCountryCode} · ${exitInfo.ip}'
                                : exitInfo.ip,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: scheme.primary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                if (!_editing)
                  Material(
                    color: containerBg,
                    borderRadius: BorderRadius.circular(9),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _editing = true);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Text(
                          trArgs('Manage ({count})', {
                            'count': selectedServices.length,
                          }),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _QuickActionChip(
                        label: tr('Select All'),
                        bgColor: containerBg,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          notifier.setUnlockCheckServices([
                            for (final s in UnlockServiceId.values) s.name,
                          ]);
                        },
                      ),
                      const SizedBox(width: 6),
                      _QuickActionChip(
                        label: tr('Clear'),
                        bgColor: containerBg,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          notifier.setUnlockCheckServices(const []);
                        },
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 12),

            // Body Content
            Flexible(
              child: SingleChildScrollView(
                child: _editing
                    ? _buildEditCatalog(
                        context: context,
                        scheme: scheme,
                        tileBg: tileBg,
                        selectedKeys: selectedKeys.toSet(),
                        notifier: notifier,
                      )
                    : _buildResultsList(
                        context: context,
                        uiState: ui,
                        scheme: scheme,
                        containerBg: containerBg,
                        selectedServices: selectedServices,
                        results: results,
                        isConnected: isConnected,
                        isProbing: isProbing,
                      ),
              ),
            ),

            const SizedBox(height: 14),

            // Footer Action Buttons
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (!_editing) ...[
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(tr('Close')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: (!isConnected ||
                            selectedServices.isEmpty ||
                            isProbing)
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            notifier.refreshExitAndUnlocks();
                          },
                    child: Text(isProbing ? tr('Checking...') : tr('Recheck')),
                  ),
                ] else
                  FilledButton(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      if (selectedServices.isEmpty) {
                        Navigator.of(context).pop();
                      } else {
                        setState(() => _editing = false);
                      }
                    },
                    child: Text(tr('Done')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultsList({
    required BuildContext context,
    required AppUiState uiState,
    required ColorScheme scheme,
    required Color containerBg,
    required List<UnlockServiceId> selectedServices,
    required Map<UnlockServiceId, ServiceUnlockResult> results,
    required bool isConnected,
    required bool isProbing,
  }) {
    final dividerColor = scheme.onSurface.withValues(alpha: 0.08);
    return Container(
      decoration: BoxDecoration(
        color: containerBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: scheme.onSurface.withValues(alpha: 0.06),
          width: 0.7,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < selectedServices.length; i++) ...[
            if (i > 0)
              Divider(
                height: 0.6,
                thickness: 0.6,
                indent: 56,
                endIndent: 16,
                color: dividerColor,
              ),
            _UnlockResultRow(
              service: selectedServices[i],
              result: results[selectedServices[i]],
              resolvedNodeName: !isConnected
                  ? ''
                  : ((results[selectedServices[i]]
                              ?.nodeName
                              .trim()
                              .isNotEmpty ==
                          true)
                      ? results[selectedServices[i]]!.nodeName.trim()
                      : AppStateNotifier.resolveConcreteNodeForUnlockService(
                          service: selectedServices[i],
                          uiState: uiState,
                        )),
              isConnected: isConnected,
              isProbingAll: isProbing,
            ),
          ],
          if (selectedServices.isEmpty)
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _editing = true);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(7.5),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.add_rounded,
                            size: 17,
                            color: scheme.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            tr('Add Service'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEditCatalog({
    required BuildContext context,
    required ColorScheme scheme,
    required Color tileBg,
    required Set<String> selectedKeys,
    required AppStateNotifier notifier,
  }) {
    final aiServices =
        UnlockServiceId.values.where((s) => s.isAi).toList(growable: false);
    final mediaServices =
        UnlockServiceId.values.where((s) => !s.isAi).toList(growable: false);

    Widget buildGroup(String title, List<UnlockServiceId> items) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 7),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: items.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              mainAxisExtent: 46,
            ),
            itemBuilder: (ctx, idx) {
              final svc = items[idx];
              final selected = selectedKeys.contains(svc.name);
              return Material(
                color: selected
                    ? scheme.primary.withValues(alpha: 0.11)
                    : tileBg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                  side: BorderSide(
                    color: selected
                        ? scheme.primary.withValues(alpha: 0.42)
                        : scheme.onSurface.withValues(alpha: 0.08),
                    width: 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    notifier.toggleUnlockCheckService(svc);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    child: Row(
                      children: [
                        ServiceBrandIcon.forUnlockService(
                          service: svc,
                          size: 24,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            svc.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: selected
                                  ? scheme.primary
                                  : scheme.onSurface,
                            ),
                          ),
                        ),
                        Container(
                          width: 17,
                          height: 17,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: selected
                                ? scheme.primary
                                : Colors.transparent,
                            border: Border.all(
                              color: selected
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant
                                      .withValues(alpha: 0.45),
                              width: 1.5,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: selected
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 11.5,
                                  color: scheme.onPrimary,
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        buildGroup(tr('AI Services'), aiServices),
        const SizedBox(height: 14),
        buildGroup(tr('Streaming'), mediaServices),
      ],
    );
  }
}

class _UnlockResultRow extends StatelessWidget {
  const _UnlockResultRow({
    required this.service,
    required this.result,
    required this.resolvedNodeName,
    required this.isConnected,
    required this.isProbingAll,
  });

  final UnlockServiceId service;
  final ServiceUnlockResult? result;
  final String resolvedNodeName;
  final bool isConnected;
  final bool isProbingAll;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = !isConnected
        ? null
        : (result?.status ??
            (isProbingAll ? UnlockStatus.probing : null));

    final Color badgeColor;
    final String badgeLabel;
    final String regionCode;

    if (!isConnected) {
      badgeColor = scheme.onSurfaceVariant;
      badgeLabel = tr('Offline');
      regionCode = '';
    } else if (status == null || status == UnlockStatus.probing) {
      badgeColor = scheme.onSurfaceVariant;
      badgeLabel = tr('Checking...');
      regionCode = '';
    } else {
      badgeColor = unlockStatusColor(status, scheme);
      badgeLabel = result!.statusLabel;
      regionCode = result!.normalizedRegion;
    }

    final showNode = isConnected && resolvedNodeName.isNotEmpty;

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: showNode ? 56 : 50),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: showNode ? 7.5 : 6,
        ),
        child: Row(
          children: [
            ServiceBrandIcon.forUnlockService(
              service: service,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    service.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (showNode) ...[
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          Icons.outbound_outlined,
                          size: 12.5,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.78),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            resolvedNodeName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (regionCode.isNotEmpty) ...[
              const SizedBox(width: 8),
              CountryFlagIcon(
                countryCode: regionCode,
                width: 15,
                height: 10.5,
                borderRadius: 2.2,
              ),
              const SizedBox(width: 4.5),
              Text(
                regionCode,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                badgeLabel,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: badgeColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  const _QuickActionChip({
    required this.label,
    required this.bgColor,
    required this.onTap,
  });

  final String label;
  final Color bgColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

Color unlockStatusColor(UnlockStatus status, ColorScheme scheme) {
  return switch (status) {
    UnlockStatus.unlocked => const Color(0xFF10B981),
    UnlockStatus.partial => const Color(0xFFF59E0B),
    UnlockStatus.restricted || UnlockStatus.failed => scheme.error,
    UnlockStatus.probing => scheme.onSurfaceVariant,
  };
}
