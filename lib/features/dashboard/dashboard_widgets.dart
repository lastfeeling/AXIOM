import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/clash_api/exit_ip_prober.dart';
import '../../core/parser/node_display_cleaner.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../../models/telemetry.dart';
import '../../ui/icons/country_flag_icon.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

/// Taller, breathable Hero Connection Card with vector Country Flag, theme-primary
/// halo power toggle, live speed bar, and `[Flag + ISO] Exit IP` strip.
class HeroConnectionCard extends ConsumerWidget {
  const HeroConnectionCard({
    super.key,
    required this.ui,
    required this.liquidGlass,
  });

  final AppUiState ui;
  final bool liquidGlass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(appStateProvider.notifier);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final isBusy = ui.connectionState == VpnConnectionState.connecting ||
        ui.connectionState == VpnConnectionState.disconnecting;
    final group = ui.activeGroup;
    final nodeCount = ui.activeGroupNodes.length;
    final selectionMode = ui.effectiveNodeSelectionMode;
    final activeNode = ui.activeNode;
    final cleanedActive =
        (!group.isFullProfile && activeNode != null)
            ? NodeDisplayCleaner.clean(activeNode)
            : null;
    final isChainedActive =
        !group.isFullProfile && (activeNode?.isChained ?? false);

    final isSpacious = ui.data.settings.nodeListLayout == NodeListLayout.spacious;
    final String activeTitle;
    final String activeSubtitle;

    if (group.isFullProfile) {
      activeTitle = ui.activeDisplayNodeName;
      activeSubtitle = '${group.name} · 配置档分流';
    } else if (ui.isAutoFastestSelected) {
      activeTitle = ui.activeDisplayNodeName;
      activeSubtitle = '${group.name} · 自动最低延迟';
    } else if (cleanedActive != null) {
      activeTitle = isSpacious ? activeNode!.name : cleanedActive.fullCleanTitle;
      activeSubtitle = isSpacious
          ? activeNode!.protocol.displayName
          : cleanedActive.heroSubtitle;
    } else {
      activeTitle = '未选择节点';
      activeSubtitle = '${group.name} · $nodeCount 个节点';
    }

    final activeDelay = (!group.isFullProfile && !ui.isAutoFastestSelected)
        ? (activeNode?.latencyMs ?? activeNode?.tcpPingMs)
        : null;

    final showExitIpRow = isConnected ||
        ui.exitIp != null ||
        ui.isProbingExitIp ||
        ui.exitIpError != null;

    final isWide = MediaQuery.sizeOf(context).width >= 720;

    if (isWide) {
      return _buildDesktopStatusBar(
        context: context,
        scheme: scheme,
        notifier: notifier,
        isConnected: isConnected,
        isBusy: isBusy,
        group: group,
        nodeCount: nodeCount,
        activeTitle: activeTitle,
        activeSubtitle: activeSubtitle,
        activeDelay: activeDelay,
        selectionMode: selectionMode,
        isChainedActive: isChainedActive,
        showExitIpRow: showExitIpRow,
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      highlighted: isConnected,
      borderRadius: 24,
      padding: EdgeInsets.zero,
      child: Stack(
        children: [
          // Organic right-side scalloped wave wash (neutral when idle -> primary tint when connected)
          Positioned.fill(
            child: IgnorePointer(
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(
                  end: isConnected
                      ? scheme.primary.withValues(alpha: isDark ? 0.14 : 0.095)
                      : scheme.onSurface.withValues(alpha: isDark ? 0.04 : 0.035),
                ),
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                builder: (_, color, _) => CustomPaint(
                  painter: _HeroWaveWashPainter(
                    color: color ?? Colors.transparent,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 16, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Status + Mode Badges
                          Row(
                            children: [
                              Container(
                                width: 8.5,
                                height: 8.5,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isConnected
                                      ? const Color(0xFF10B981)
                                      : (isBusy
                                          ? const Color(0xFFF59E0B)
                                          : scheme.outline),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                ui.connectionState.displayName,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: isConnected
                                      ? const Color(0xFF10B981)
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                              if (group.isFullProfile) ...[
                                const SizedBox(width: 8),
                                _HeroMiniBadge(
                                  label: '配置档',
                                  color: scheme.onSurfaceVariant,
                                  bgColor: MifanSurfaceLevel.block.colorOf(scheme),
                                ),
                              ] else if (selectionMode ==
                                  NodeSelectionMode.smart) ...[
                                const SizedBox(width: 8),
                                _HeroMiniBadge(
                                  label: '智能避障',
                                  color: scheme.tertiary,
                                  bgColor:
                                      scheme.tertiary.withValues(alpha: 0.12),
                                ),
                              ],
                              if (isChainedActive) ...[
                                const SizedBox(width: 6),
                                _HeroMiniBadge(
                                  label: '链式',
                                  color: scheme.primary,
                                  bgColor:
                                      scheme.primary.withValues(alpha: 0.12),
                                ),
                              ],
                              if (!Platform.isAndroid && !Platform.isIOS) ...[
                                const SizedBox(width: 6),
                                GestureDetector(
                                  onTap: () {
                                    const modes = [
                                      InboundTakeoverMode.systemProxy,
                                      InboundTakeoverMode.tun,
                                      InboundTakeoverMode.proxyOnly,
                                    ];
                                    final nextMode = modes[(modes.indexOf(
                                                ui.data.settings.takeoverMode) +
                                            1) %
                                        modes.length];
                                    notifier
                                        .setTakeoverModeAndReconnectIfNeeded(
                                      nextMode,
                                    );
                                  },
                                  child: _HeroMiniBadge(
                                    label: ui.data.settings.takeoverMode
                                        .shortLabel,
                                    color: scheme.onSurfaceVariant,
                                    bgColor:
                                        MifanSurfaceLevel.block.colorOf(scheme),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 9),

                          // 2. Clean 1-2 line Node Title + snug Latency Pill right beside it
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Flexible(
                                fit: FlexFit.loose,
                                child: Text(
                                  activeTitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    height: 1.25,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                              ),
                              if (activeDelay != null && activeDelay != 0) ...[
                                const SizedBox(width: 8),
                                _LatencyPill(delayMs: activeDelay),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            activeSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),

                    // M3 Expressive Circle (Play ▶) -> 9-Lobe Scalloped Cookie (Pause ||)
                    _ExpressiveConnectButton(
                      isConnected: isConnected,
                      isBusy: isBusy,
                      onTap: () {
                        HapticFeedback.mediumImpact();
                        notifier.toggleConnect();
                      },
                    ),
                  ],
                ),

                const SizedBox(height: 11),

                // 3. Speed Readout Row (Connected) or concise action prompt (Disconnected)
                Row(
                  children: [
                    Expanded(
                      child: isConnected
                          ? RepaintBoundary(
                              child: Consumer(
                                builder: (context, ref, _) {
                                  final traffic = ref.watch(liveTrafficProvider);
                                  return Row(
                                    children: [
                                      Text(
                                        '↑ ${formatSpeed(traffic.upBytesPerSec)}',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: scheme.onSurfaceVariant,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        width: 1,
                                        height: 11,
                                        margin: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        color: scheme.onSurface
                                            .withValues(alpha: 0.12),
                                      ),
                                      Text(
                                        '↓ ${formatSpeed(traffic.downBytesPerSec)}',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: scheme.onSurfaceVariant,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            )
                          : Text(
                              '点击右侧按钮连接',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                    ),
                  ],
                ),

                // 4. Exit IP & Flag/Country Badge Row
                if (showExitIpRow) ...[
                  const SizedBox(height: 10),
                  Divider(
                    height: 0.6,
                    thickness: 0.6,
                    color: scheme.onSurface.withValues(alpha: 0.08),
                  ),
                  const SizedBox(height: 9),
                  _ExitIpStrip(
                    exitIp: ui.exitIp,
                    isProbing: ui.isProbingExitIp,
                    error: ui.exitIpError,
                    activeDelayMs: null,
                    canRefresh: isConnected,
                    onRefresh: () {
                      HapticFeedback.selectionClick();
                      notifier.refreshExitIp();
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopStatusBar({
    required BuildContext context,
    required ColorScheme scheme,
    required AppStateNotifier notifier,
    required bool isConnected,
    required bool isBusy,
    required SubscriptionGroup group,
    required int nodeCount,
    required String activeTitle,
    required String activeSubtitle,
    required int? activeDelay,
    required NodeSelectionMode selectionMode,
    required bool isChainedActive,
    required bool showExitIpRow,
  }) {
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);

    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      highlighted: isConnected,
      borderRadius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isConnected
                  ? const Color(0xFF10B981)
                  : (isBusy ? const Color(0xFFF59E0B) : scheme.outline),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        activeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (activeDelay != null && activeDelay > 0) ...[
                      const SizedBox(width: 8),
                      _LatencyPill(delayMs: activeDelay),
                    ],
                    if (!group.isFullProfile &&
                        selectionMode == NodeSelectionMode.smart) ...[
                      const SizedBox(width: 8),
                      _HeroMiniBadge(
                        label: '智能避障',
                        color: scheme.tertiary,
                        bgColor: scheme.tertiary.withValues(alpha: 0.12),
                      ),
                    ],
                    if (isChainedActive) ...[
                      const SizedBox(width: 6),
                      _HeroMiniBadge(
                        label: '链式',
                        color: scheme.primary,
                        bgColor: scheme.primary.withValues(alpha: 0.12),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                if (isConnected)
                  RepaintBoundary(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final traffic = ref.watch(liveTrafficProvider);
                        return Text(
                          '${ui.connectionState.displayName} · $activeSubtitle · ↑ ${formatSpeed(traffic.upBytesPerSec)}  ↓ ${formatSpeed(traffic.downBytesPerSec)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        );
                      },
                    ),
                  )
                else
                  Text(
                    '${ui.connectionState.displayName} · $activeSubtitle',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (showExitIpRow) ...[
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Material(
                color: blockBg,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: isConnected ? notifier.refreshExitIp : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: _ExitIpStrip(
                      exitIp: ui.exitIp,
                      isProbing: ui.isProbingExitIp,
                      error: ui.exitIpError,
                      activeDelayMs: null,
                      canRefresh: isConnected,
                      compact: true,
                      onRefresh: null,
                    ),
                  ),
                ),
              ),
            ),
          ] else if (group.isFullProfile) ...[
            const SizedBox(width: 10),
            _HeroMiniBadge(
              label: '配置档分流',
              color: scheme.onSurfaceVariant,
              bgColor: blockBg,
            ),
          ],
          const SizedBox(width: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: isBusy ? null : notifier.toggleConnect,
            icon: isBusy
                ? SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: scheme.onPrimary,
                    ),
                  )
                : Icon(
                    isConnected
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 18,
                  ),
            label: Text(
              isConnected ? '断开代理' : '启动代理',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Organic scalloped right-side accent wash behind [_ExpressiveConnectButton].
class _HeroWaveWashPainter extends CustomPainter {
  const _HeroWaveWashPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0 || size.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // Gentle organic wavy left edge framing the right ~34% connect button zone
    final baseX = size.width * 0.67;
    const waveAmp = 6.5;
    const steps = 48;
    final path = Path()..moveTo(size.width, 0);
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final y = size.height * t;
      final x = baseX +
          math.sin(t * math.pi * 3.0 + 0.5) * waveAmp +
          (t * size.width * 0.04);
      if (i == 0) {
        path.lineTo(x, 0);
      } else {
        path.lineTo(x, y);
      }
    }
    path
      ..lineTo(size.width, size.height)
      ..close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_HeroWaveWashPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Material 3 Expressive Connect Button:
/// - Disconnected: inviting solid primary circle + rounded white Play (`▶`)
/// - Connected: smoothly morphs into a 9-lobe scalloped Cookie/Sunny badge + white Pause (`||`)
/// Uses a finite 380ms spring transition so widget tests settle cleanly without battery drain.
class _ExpressiveConnectButton extends StatelessWidget {
  const _ExpressiveConnectButton({
    required this.isConnected,
    required this.isBusy,
    required this.onTap,
  });

  final bool isConnected;
  final bool isBusy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Semantics(
      button: true,
      label: isConnected ? '断开代理' : '启动代理',
      child: GestureDetector(
        onTap: isBusy ? null : onTap,
        child: SizedBox(
          width: 64,
          height: 64,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: isConnected ? 1.0 : 0.0),
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutBack,
            builder: (context, morph, child) {
              return CustomPaint(
                painter: _ScallopedMorphPainter(
                  color: scheme.primary,
                  morph: morph,
                  elevated: isConnected,
                ),
                child: child,
              );
            },
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => ScaleTransition(
                  scale: Tween<double>(begin: 0.72, end: 1.0).animate(anim),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: isBusy
                    ? SizedBox(
                        key: const ValueKey('busy'),
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: scheme.onPrimary,
                        ),
                      )
                    : isConnected
                        ? CustomPaint(
                            key: const ValueKey('pause'),
                            size: const Size(20, 20),
                            painter: _RoundedPauseIconPainter(
                              color: scheme.onPrimary,
                            ),
                          )
                        : CustomPaint(
                            key: const ValueKey('play'),
                            size: const Size(22, 22),
                            painter: _RoundedPlayIconPainter(
                              color: scheme.onPrimary,
                            ),
                          ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScallopedMorphPainter extends CustomPainter {
  const _ScallopedMorphPainter({
    required this.color,
    required this.morph,
    required this.elevated,
  });

  final Color color;
  final double morph;
  final bool elevated;

  @override
  void paint(Canvas canvas, Size size) {
    final t = morph.clamp(0.0, 1.08);
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = size.shortestSide / 2 - 2.0;
    final baseR = maxR * (1.0 - 0.062 * t);
    final lobeAmp = maxR * 0.082 * t;
    final rotation = t * (math.pi / 9);
    const lobes = 9;
    const samples = 180;

    final path = Path();
    for (var i = 0; i <= samples; i++) {
      final theta = (i / samples) * math.pi * 2;
      final r = baseR + lobeAmp * math.cos(lobes * (theta - rotation));
      final pt = Offset(
        center.dx + r * math.cos(theta),
        center.dy + r * math.sin(theta),
      );
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();

    // Soft primary ambient halo
    final shadowPaint = Paint()
      ..color = color.withValues(alpha: elevated ? 0.34 : 0.24)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, elevated ? 10.0 : 6.5);
    canvas.save();
    canvas.translate(0, elevated ? 3.0 : 2.5);
    canvas.drawPath(path, shadowPaint);
    canvas.restore();

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(path, fillPaint);
  }

  @override
  bool shouldRepaint(_ScallopedMorphPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.morph != morph ||
      oldDelegate.elevated != elevated;
}

class _RoundedPlayIconPainter extends CustomPainter {
  const _RoundedPlayIconPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // Optically centered rounded triangle (matches Material 3 Expressive Play glyph)
    final cx = size.width * 0.54;
    final cy = size.height * 0.5;
    final r = size.shortestSide * 0.40;
    final p1 = Offset(cx - r * 0.78, cy - r * 0.88);
    final p2 = Offset(cx + r * 0.96, cy);
    final p3 = Offset(cx - r * 0.78, cy + r * 0.88);

    const cr = 2.6;
    Path buildRoundedTriangle(Offset a, Offset b, Offset c) {
      Offset lerpEdge(Offset from, Offset to, double dist) {
        final d = (to - from).distance;
        return Offset.lerp(from, to, (dist / d).clamp(0.0, 0.45))!;
      }

      final path = Path()
        ..moveTo(lerpEdge(a, b, cr).dx, lerpEdge(a, b, cr).dy)
        ..lineTo(lerpEdge(b, a, cr).dx, lerpEdge(b, a, cr).dy)
        ..quadraticBezierTo(b.dx, b.dy, lerpEdge(b, c, cr).dx, lerpEdge(b, c, cr).dy)
        ..lineTo(lerpEdge(c, b, cr).dx, lerpEdge(c, b, cr).dy)
        ..quadraticBezierTo(c.dx, c.dy, lerpEdge(c, a, cr).dx, lerpEdge(c, a, cr).dy)
        ..lineTo(lerpEdge(a, c, cr).dx, lerpEdge(a, c, cr).dy)
        ..quadraticBezierTo(a.dx, a.dy, lerpEdge(a, b, cr).dx, lerpEdge(a, b, cr).dy)
        ..close();
      return path;
    }

    canvas.drawPath(buildRoundedTriangle(p1, p2, p3), paint);
  }

  @override
  bool shouldRepaint(_RoundedPlayIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _RoundedPauseIconPainter extends CustomPainter {
  const _RoundedPauseIconPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    const barW = 4.4;
    const barH = 15.6;
    const gap = 4.8;
    final top = (size.height - barH) / 2;
    final left1 = (size.width - (barW * 2 + gap)) / 2;
    final left2 = left1 + barW + gap;
    const radius = Radius.circular(99);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(left1, top, barW, barH), radius),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(left2, top, barW, barH), radius),
      paint,
    );
  }

  @override
  bool shouldRepaint(_RoundedPauseIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _LatencyPill extends StatelessWidget {
  const _LatencyPill({required this.delayMs});

  final int delayMs;

  @override
  Widget build(BuildContext context) {
    final color = MifanTheme.latencyColor(delayMs, context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        formatLatency(delayMs),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _HeroMiniBadge extends StatelessWidget {
  const _HeroMiniBadge({
    required this.label,
    required this.color,
    required this.bgColor,
  });

  final String label;
  final Color color;
  final Color bgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

/// Clickable multi-source racing Exit IP strip with `[Flag + ISO Code]` pill.
class _ExitIpStrip extends StatelessWidget {
  const _ExitIpStrip({
    required this.exitIp,
    required this.isProbing,
    required this.error,
    required this.activeDelayMs,
    required this.canRefresh,
    this.compact = false,
    required this.onRefresh,
  });

  final ExitIpInfo? exitIp;
  final bool isProbing;
  final String? error;
  final int? activeDelayMs;
  final bool canRefresh;
  final bool compact;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final info = exitIp;

    Widget content;
    if (isProbing && info == null) {
      content = Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: scheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '检测出口 IP',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (!compact) const Spacer(),
          if (!compact && activeDelayMs != null && activeDelayMs! > 0)
            _LatencyPill(delayMs: activeDelayMs!),
        ],
      );
    } else if (info != null) {
      final code = info.normalizedCountryCode;
      content = Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          if (code.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.11),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CountryFlagIcon(
                    countryCode: code,
                    width: 17,
                    height: 12,
                    borderRadius: 2.5,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    code,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: scheme.primary,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 9),
          ] else ...[
            Icon(Icons.public_rounded, size: 15, color: scheme.primary),
            const SizedBox(width: 6),
          ],
          if (compact)
            Flexible(
              child: Text(
                info.ip,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            )
          else
            Expanded(
              child: Text(
                info.ip,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          if (!compact && activeDelayMs != null && activeDelayMs! > 0) ...[
            const SizedBox(width: 8),
            _LatencyPill(delayMs: activeDelayMs!),
          ],
          if (canRefresh) ...[
            const SizedBox(width: 8),
            isProbing
                ? SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.7,
                      color: scheme.primary,
                    ),
                  )
                : Icon(
                    Icons.refresh_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
          ],
        ],
      );
    } else {
      content = Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          Icon(
            Icons.public_off_rounded,
            size: 15,
            color: error != null ? scheme.error : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          if (compact)
            Flexible(
              child: Text(
                error != null ? '出口检测失败 · 重试' : '检测出口 IP',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: error != null ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            )
          else
            Expanded(
              child: Text(
                error != null ? '出口检测失败 · 重试' : '检测出口 IP',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: error != null ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ),
          if (!compact && activeDelayMs != null && activeDelayMs! > 0) ...[
            const SizedBox(width: 8),
            _LatencyPill(delayMs: activeDelayMs!),
          ],
          if (canRefresh) ...[
            const SizedBox(width: 8),
            Icon(
              Icons.refresh_rounded,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ],
      );
    }

    if (onRefresh == null) return content;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canRefresh ? onRefresh : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
          child: content,
        ),
      ),
    );
  }
}

/// Compact single-row flat Routing Preset bar (`规则 | 海外 | 全局 | 直连`).
/// Adheres to the 3-tier corner radius hierarchy: outer card 20dp, inner pill 14dp.
class DashboardRoutingModeBar extends StatelessWidget {
  const DashboardRoutingModeBar({
    super.key,
    required this.routingPreset,
    required this.onRoutingPresetChanged,
  });

  final RoutingPreset routingPreset;
  final ValueChanged<RoutingPreset> onRoutingPresetChanged;

  static (IconData, String) _presetSpec(RoutingPreset p) => switch (p) {
        RoutingPreset.bypassLanAndCn => (Icons.alt_route_rounded, '规则'),
        RoutingPreset.gfwOnly => (Icons.flight_takeoff_rounded, '海外'),
        RoutingPreset.globalProxy => (Icons.language_rounded, '全局'),
        RoutingPreset.directAll => (Icons.near_me_outlined, '直连'),
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    const presets = RoutingPreset.values;

    return Container(
      padding: const EdgeInsets.all(3.5),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          for (var i = 0; i < presets.length; i++) ...[
            if (i > 0) const SizedBox(width: 3),
            Expanded(
              child: _buildItem(
                scheme: scheme,
                preset: presets[i],
                selected: routingPreset == presets[i],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildItem({
    required ColorScheme scheme,
    required RoutingPreset preset,
    required bool selected,
  }) {
    final (icon, label) = _presetSpec(preset);
    final fg = selected ? scheme.onPrimary : scheme.onSurface;
    final iconColor = selected ? scheme.onPrimary : scheme.onSurfaceVariant;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (selected) return;
        HapticFeedback.selectionClick();
        onRoutingPresetChanged(preset);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        curve: Curves.easeOutCubic,
        height: 42,
        decoration: BoxDecoration(
          color: selected ? scheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: iconColor),
            const SizedBox(width: 5),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Unified 20dp Node Section Card merging:
/// 1) Group picker header + icon-only sort dropdown + optional quick speed-test CTA
/// 2) Dedicated quota progress row (never crushes group name)
/// 3) Embedded 3-way selection strategy strip (`手动 | 自动 | 智能`)
/// 4) Hairline-divided collapsible regional rows (`Flag + Region + Count`, `当前` badge,
///    expanded-only clickable `选最快` pill, and equal-height multi-column node grid)
class UnifiedNodeShellCard extends StatelessWidget {
  const UnifiedNodeShellCard({
    super.key,
    required this.activeGroup,
    required this.nodeCount,
    required this.groupCount,
    required this.hasAnyLatency,
    required this.isTestingLatency,
    this.packageSummary = '',
    this.quotaRatio,
    this.showStrategyStrip = true,
    required this.selectionMode,
    required this.onSelectionModeChanged,
    required this.onOpenPicker,
    required this.onSortSelected,
    this.onQuickSpeedTest,
    this.buckets = const [],
    this.expandedRegions = const {},
    this.selectedNodeId,
    this.testingNodeIds = const {},
    this.sourceNamesById = const {},
    this.nodeListLayout = NodeListLayout.standard,
    this.onToggleRegion,
    this.onSelectNode,
    this.onPickFastestNode,
    this.onNodeContextMenu,
  });

  final SubscriptionGroup activeGroup;
  final int nodeCount;
  final int groupCount;
  final bool hasAnyLatency;
  final bool isTestingLatency;
  final String packageSummary;
  final double? quotaRatio;
  final bool showStrategyStrip;
  final NodeSelectionMode selectionMode;
  final ValueChanged<NodeSelectionMode> onSelectionModeChanged;
  final VoidCallback onOpenPicker;
  final ValueChanged<NodeSortMode> onSortSelected;
  final VoidCallback? onQuickSpeedTest;
  final List<RegionalNodeBucket> buckets;
  final Set<String> expandedRegions;
  final String? selectedNodeId;
  final Set<String> testingNodeIds;
  final Map<String, String> sourceNamesById;
  final NodeListLayout nodeListLayout;
  final ValueChanged<String>? onToggleRegion;
  final ValueChanged<ProxyNode>? onSelectNode;
  final ValueChanged<ProxyNode>? onPickFastestNode;
  final void Function(Offset globalPosition, ProxyNode node)? onNodeContextMenu;

  static (IconData, String) _selectionSpec(NodeSelectionMode m) => switch (m) {
        NodeSelectionMode.manual => (Icons.touch_app_outlined, '手动'),
        NodeSelectionMode.auto => (Icons.hdr_auto_outlined, '自动'),
        NodeSelectionMode.smart => (Icons.psychology_outlined, '智能'),
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);
    final dividerColor = scheme.onSurface.withValues(alpha: 0.08);
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    // Avoid falsely highlighting the sort icon as "sorted by latency" when no node has latency yet
    final effectiveSort = (!hasAnyLatency &&
            activeGroup.sortMode == NodeSortMode.latency)
        ? NodeSortMode.defaultOrder
        : activeGroup.sortMode;

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Group Picker Header + Quick Test + Pure Icon Sort Dropdown
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: groupCount > 1 ? onOpenPicker : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 5,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            activeGroup.isAggregated
                                ? Icons.hub_outlined
                                : (activeGroup.isFullProfile
                                    ? Icons.layers_outlined
                                    : (activeGroup.isRemote
                                        ? Icons.cloud_done_outlined
                                        : Icons.folder_outlined)),
                            size: 18,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            fit: FlexFit.loose,
                            child: Text(
                              activeGroup.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: blockBg,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '$nodeCount',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          if (groupCount > 1) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 19,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (!hasAnyLatency &&
                    nodeCount > 0 &&
                    onQuickSpeedTest != null) ...[
                  const SizedBox(width: 6),
                  Material(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: isTestingLatency ? null : onQuickSpeedTest,
                      child: SizedBox(
                        height: 36,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isTestingLatency)
                                SizedBox(
                                  width: 13,
                                  height: 13,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: scheme.primary,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.bolt_outlined,
                                  size: 15,
                                  color: scheme.primary,
                                ),
                              const SizedBox(width: 3),
                              Text(
                                '测速',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                if (isWide)
                  Container(
                    height: 36,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: blockBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final mode in NodeSortMode.values)
                          InkWell(
                            borderRadius: BorderRadius.circular(9),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              onSortSelected(mode);
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: effectiveSort == mode
                                    ? (isDark
                                        ? scheme.primary.withValues(alpha: 0.18)
                                        : cardBg)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(
                                switch (mode) {
                                  NodeSortMode.defaultOrder => '默认',
                                  NodeSortMode.latency => '延迟',
                                  NodeSortMode.name => '名称',
                                },
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: effectiveSort == mode
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: effectiveSort == mode
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  )
                else
                  Material(
                    color: effectiveSort == NodeSortMode.defaultOrder
                        ? blockBg
                        : scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: PopupMenuButton<NodeSortMode>(
                      tooltip: '节点排序',
                      onSelected: (mode) {
                        HapticFeedback.selectionClick();
                        onSortSelected(mode);
                      },
                      itemBuilder: (_) => [
                        for (final mode in NodeSortMode.values)
                          CheckedPopupMenuItem<NodeSortMode>(
                            value: mode,
                            checked: activeGroup.sortMode == mode,
                            child: Text(mode.displayName),
                          ),
                      ],
                      child: SizedBox(
                        width: 36,
                        height: 36,
                        child: Icon(
                          Icons.swap_vert_rounded,
                          size: 19,
                          color: effectiveSort == NodeSortMode.defaultOrder
                              ? scheme.onSurfaceVariant
                              : scheme.primary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // 2. Dedicated Quota Row (never squeezes group name)
          if (packageSummary.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 14, 9),
              child: Row(
                children: [
                  if (quotaRatio != null) ...[
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: quotaRatio!.clamp(0.0, 1.0),
                          minHeight: 4,
                          backgroundColor: blockBg,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            scheme.primary.withValues(alpha: 0.78),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Text(
                    packageSummary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),

          // 3. Embedded Selection Strategy Strip (`手动 | 自动 | 智能`)
          if (showStrategyStrip)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: blockBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < NodeSelectionMode.values.length; i++) ...[
                      if (i > 0) const SizedBox(width: 3),
                      Expanded(
                        child: _buildStrategyPill(
                          scheme: scheme,
                          isDark: isDark,
                          cardBg: cardBg,
                          mode: NodeSelectionMode.values[i],
                          selected:
                              selectionMode == NodeSelectionMode.values[i],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

          // 4. Merged Hairline-Divided Regional Rows inside the same 20dp card
          if (buckets.isNotEmpty) ...[
            Divider(height: 0.6, thickness: 0.6, color: dividerColor),
            for (var i = 0; i < buckets.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  indent: 14,
                  endIndent: 14,
                  color: dividerColor,
                ),
              _buildRegionSection(
                context: context,
                scheme: scheme,
                bucket: buckets[i],
                expanded: expandedRegions.contains(buckets[i].key),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildStrategyPill({
    required ColorScheme scheme,
    required bool isDark,
    required Color cardBg,
    required NodeSelectionMode mode,
    required bool selected,
  }) {
    final (icon, label) = _selectionSpec(mode);
    final fg = selected ? scheme.primary : scheme.onSurfaceVariant;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (selected) return;
        HapticFeedback.selectionClick();
        onSelectionModeChanged(mode);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        height: 36,
        decoration: BoxDecoration(
          color: selected
              ? (isDark ? scheme.primary.withValues(alpha: 0.18) : cardBg)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          boxShadow: (selected && !isDark)
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : const [],
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15.5, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRegionSection({
    required BuildContext context,
    required ColorScheme scheme,
    required RegionalNodeBucket bucket,
    required bool expanded,
  }) {
    final hasActive = selectedNodeId != null &&
        bucket.items.any((item) => item.node.id == selectedNodeId);
    final fastest = bucket.fastestLatencyMs;
    final fastestNode = bucket.fastestNode;
    final fastestColor = fastest != null && fastest > 0
        ? MifanTheme.latencyColor(fastest, context)
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onToggleRegion?.call(bucket.key);
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        if (bucket.countryCode.isNotEmpty) ...[
                          CountryFlagIcon(
                            countryCode: bucket.countryCode,
                            width: 20,
                            height: 14,
                            borderRadius: 3,
                          ),
                          const SizedBox(width: 9),
                        ],
                        Flexible(
                          child: Text(
                            bucket.regionName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${bucket.items.length}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (!expanded && hasActive) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '当前',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (fastest != null && fastest > 0 && fastestColor != null)
                    (expanded &&
                            fastestNode != null &&
                            onPickFastestNode != null)
                        ? Material(
                            color: fastestColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                onPickFastestNode!(fastestNode);
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                child: Text(
                                  '选最快 ${formatLatency(fastest)}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: fastestColor,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          )
                        : Text(
                            '最快 ${formatLatency(fastest)}',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: fastestColor,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: expanded ? 0.0 : 0.5,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.keyboard_arrow_up_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final isSpacious = nodeListLayout == NodeListLayout.spacious;
                final cols = isSpacious
                    ? 1
                    : (w >= 980
                        ? 5
                        : (w >= 720 ? 4 : (w >= 500 ? 3 : 2)));
                const gap = 8.0;

                if (cols == 1) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < bucket.items.length; i++) ...[
                        if (i > 0) const SizedBox(height: gap),
                        _buildRegionalTile(bucket.items[i], true),
                      ],
                    ],
                  );
                }

                final rows = <Widget>[];
                for (var start = 0;
                    start < bucket.items.length;
                    start += cols) {
                  if (rows.isNotEmpty) {
                    rows.add(const SizedBox(height: gap));
                  }
                  final rowChildren = <Widget>[];
                  for (var col = 0; col < cols; col++) {
                    if (col > 0) rowChildren.add(const SizedBox(width: gap));
                    final idx = start + col;
                    if (idx < bucket.items.length) {
                      rowChildren.add(
                        Expanded(
                          child: _buildRegionalTile(bucket.items[idx], false),
                        ),
                      );
                    } else {
                      rowChildren.add(const Expanded(child: SizedBox.shrink()));
                    }
                  }
                  rows.add(
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: rowChildren,
                      ),
                    ),
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: rows,
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildRegionalTile(CleanedNodeDisplay cleaned, bool isSpacious) {
    final node = cleaned.node;
    final delay = node.latencyMs ?? node.tcpPingMs;
    final srcLabel =
        node.sourceId != null ? sourceNamesById[node.sourceId] : null;
    final rawSub = srcLabel != null && srcLabel.isNotEmpty
        ? '$srcLabel · ${node.protocol.displayName}'
        : node.protocol.displayName;

    final tile = UnifiedNodeGridTile(
      label: isSpacious ? node.name : cleaned.regionalShortTitle,
      customSubLabel:
          isSpacious ? rawSub : cleaned.buildSubtitle(sourceLabel: srcLabel),
      memberNode: node,
      selected: node.id == selectedNodeId,
      isTesting: testingNodeIds.contains(node.id),
      delayMs: delay,
      nestedInCard: true,
      spacious: isSpacious,
      onTap: () {
        HapticFeedback.selectionClick();
        onSelectNode?.call(node);
      },
    );

    if (onNodeContextMenu == null) return tile;
    return GestureDetector(
      onSecondaryTapUp: (d) => onNodeContextMenu!(d.globalPosition, node),
      onLongPressStart: (d) {
        HapticFeedback.mediumImpact();
        onNodeContextMenu!(d.globalPosition, node);
      },
      child: tile,
    );
  }
}

/// Searchable bottom sheet for switching between many subscriptions/groups (10–50+).
class GroupPickerSheet extends StatefulWidget {
  const GroupPickerSheet({
    super.key,
    required this.groups,
    required this.activeGroupId,
    required this.nodeCountOf,
    required this.onSelected,
  });

  final List<SubscriptionGroup> groups;
  final String activeGroupId;
  final int Function(String groupId) nodeCountOf;
  final ValueChanged<String> onSelected;

  @override
  State<GroupPickerSheet> createState() => _GroupPickerSheetState();
}

class _GroupPickerSheetState extends State<GroupPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.groups
        : widget.groups
            .where((g) => g.name.toLowerCase().contains(q))
            .toList();

    return DraggableScrollableSheet(
      initialChildSize: widget.groups.length > 6 ? 0.72 : 0.50,
      minChildSize: 0.36,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 12, 8),
            child: Row(
              children: [
                Text(
                  '切换分组 (${widget.groups.length})',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          if (widget.groups.length >= 5)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded, size: 20),
                  hintText: '搜索订阅或分组',
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          Expanded(
            child: ListView.separated(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
              itemCount: filtered.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, idx) {
                final g = filtered[idx];
                final selected = g.id == widget.activeGroupId;
                final count = widget.nodeCountOf(g.id);
                final info = g.aggregatedTrafficInfo;
                return Material(
                  color: selected
                      ? scheme.primary.withValues(alpha: 0.13)
                      : MifanSurfaceLevel.card.colorOf(scheme),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: selected
                        ? BorderSide(
                            color: scheme.primary.withValues(alpha: 0.65),
                            width: 1.3,
                          )
                        : BorderSide.none,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      Navigator.pop(context);
                      widget.onSelected(g.id);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                g.isAggregated
                                    ? Icons.hub_rounded
                                    : (g.isFullProfile
                                        ? Icons.layers_rounded
                                        : (g.isRemote
                                            ? Icons.cloud_done_outlined
                                            : Icons.folder_outlined)),
                                size: 18,
                                color: selected
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  g.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: selected
                                        ? scheme.primary
                                        : scheme.onSurface,
                                  ),
                                ),
                              ),
                              if (g.isPinned) ...[
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.push_pin_rounded,
                                  size: 14,
                                  color: scheme.primary,
                                ),
                              ],
                              const SizedBox(width: 8),
                              Text(
                                '$count 节点',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              if (selected) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                              ],
                            ],
                          ),
                          if (info != null && info.totalBytes > 0) ...[
                            const SizedBox(height: 7),
                            Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(3),
                                    child: LinearProgressIndicator(
                                      value: info.usageRatio,
                                      minHeight: 3.5,
                                      backgroundColor:
                                          MifanSurfaceLevel.block.colorOf(scheme),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  '${formatBytes(info.usedBytes)} / ${formatBytes(info.totalBytes)}',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: scheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Unified equal-width 2-column (mobile) / 3-5 column (tablet/desktop) node & policy tile.
/// Removes uninformative left protocol icons to maximize title room; uses 4-tier WCAG AA latency colors.
class UnifiedNodeGridTile extends StatelessWidget {
  const UnifiedNodeGridTile({
    super.key,
    this.width,
    required this.label,
    required this.selected,
    required this.isTesting,
    this.memberNode,
    this.isPolicyGroup = false,
    this.isAutoFastest = false,
    this.sourceLabel,
    this.customSubLabel,
    this.delayMs,
    this.nestedInCard = true,
    this.spacious = false,
    this.onTap,
  });

  final double? width;
  final String label;
  final bool selected;
  final bool isTesting;
  final ProxyNode? memberNode;
  final bool isPolicyGroup;
  final bool isAutoFastest;
  final String? sourceLabel;
  final String? customSubLabel;
  final int? delayMs;
  final bool nestedInCard;
  final bool spacious;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final upper = label.toUpperCase();
    final isChained = memberNode?.isChained ?? false;

    final String subLabel;
    final Color subColor;
    if (customSubLabel != null && customSubLabel!.isNotEmpty) {
      subLabel = customSubLabel!;
      subColor = isChained ? scheme.primary : scheme.onSurfaceVariant;
    } else if (isAutoFastest) {
      subLabel = '自动 · 最低延迟';
      subColor = scheme.primary;
    } else if (isChained) {
      final base = '链式 · ${memberNode!.protocol.displayName}';
      subLabel = (sourceLabel != null && sourceLabel!.isNotEmpty)
          ? '$sourceLabel · $base'
          : base;
      subColor = scheme.primary;
    } else if (memberNode != null) {
      final cleaned = NodeDisplayCleaner.clean(memberNode!);
      subLabel = cleaned.buildSubtitle(sourceLabel: sourceLabel);
      subColor = scheme.onSurfaceVariant;
    } else if (upper == 'DIRECT') {
      subLabel = '直连';
      subColor = const Color(0xFF10B981);
    } else if (upper.startsWith('REJECT')) {
      subLabel = '拦截';
      subColor = scheme.error;
    } else if (isPolicyGroup) {
      subLabel = '策略组';
      subColor = scheme.tertiary;
    } else {
      subLabel = '节点';
      subColor = scheme.onSurfaceVariant;
    }

    final restingFill = nestedInCard
        ? MifanSurfaceLevel.block.colorOf(scheme)
        : MifanSurfaceLevel.card.colorOf(scheme);
    final bgColor = selected
        ? scheme.primary.withValues(alpha: isDark ? 0.22 : 0.11)
        : restingFill;

    final Widget tileBody = Column(
      mainAxisSize: MainAxisSize.max,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isAutoFastest) ...[
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(
                  Icons.bolt_outlined,
                  size: 14,
                  color: selected ? scheme.primary : scheme.onSurface,
                ),
              ),
              const SizedBox(width: 3),
            ] else if (isChained) ...[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.link_rounded,
                  size: 13.5,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Text(
                label,
                maxLines: spacious ? 3 : 2,
                softWrap: true,
                overflow:
                    spacious ? TextOverflow.visible : TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: spacious ? 14 : 13.5,
                  height: 1.26,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected ? scheme.primary : scheme.onSurface,
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 5),
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.check_circle_rounded,
                  size: 15,
                  color: scheme.primary,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                subLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: subColor,
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (isTesting)
              const SizedBox(
                width: 11,
                height: 11,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              )
            else if (delayMs != null)
              Text(
                formatLatency(delayMs),
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: MifanTheme.latencyColor(delayMs, context),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              )
            else if (memberNode != null)
              Text(
                '未测',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.78),
                ),
              ),
          ],
        ),
      ],
    );

    final card = Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: selected
            ? BorderSide(
                color: scheme.primary.withValues(alpha: isDark ? 0.76 : 0.56),
                width: 1.2,
              )
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: spacious ? 12 : 11,
            vertical: spacious ? 10 : 8.5,
          ),
          child: tileBody,
        ),
      ),
    );

    if (width != null) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: width!,
          maxWidth: width!,
          minHeight: 60,
        ),
        child: card,
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: card,
    );
  }
}
