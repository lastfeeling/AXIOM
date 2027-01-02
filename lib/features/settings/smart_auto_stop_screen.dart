import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/l10n/app_i18n.dart';
import '../../models/app_settings.dart';
import '../../ui/adaptive_modal.dart';
import 'settings_subscreens.dart';

/// Detected physical LAN subnet and inferred default gateway suggestion.
@immutable
class DetectedLanCandidate {
  const DetectedLanCandidate({
    required this.subnetCidr,
    required this.gatewayRule,
  });

  final String subnetCidr;
  final String gatewayRule;
}

class SmartAutoStopScreen extends ConsumerStatefulWidget {
  const SmartAutoStopScreen({
    super.key,
    this.embedded = false,
    this.onQuickDetectNetwork,
  });

  final bool embedded;
  final FutureOr<Object?> Function()? onQuickDetectNetwork;

  /// Parses comma-separated `smartAutoStopRules` into trimmed, unique rule tokens.
  static List<String> parseRuleTokens(String raw) {
    final seen = <String>{};
    final out = <String>[];
    for (final part in raw.split(RegExp(r'[,\r\n;]+'))) {
      final token = part.trim();
      if (token.isEmpty) continue;
      final key = token.toLowerCase();
      if (seen.add(key)) {
        out.add(token);
      }
    }
    return out;
  }

  /// Formats rule tokens back into normalized comma-separated storage format.
  static String serializeRuleTokens(Iterable<String> tokens) =>
      tokens.map((e) => e.trim()).where((e) => e.isNotEmpty).join(', ');

  static String statusLabel(AppSettings settings) {
    if (!settings.smartAutoStopEnabled) return tr('Off');
    final count = parseRuleTokens(settings.smartAutoStopRules).length;
    if (count == 0 && !settings.smartAutoStopOnCellular) return tr('On');
    if (count > 0) {
      return trArgs('{count} rules', <String, Object?>{'count': count});
    }
    return tr('On');
  }

  @override
  ConsumerState<SmartAutoStopScreen> createState() =>
      _SmartAutoStopScreenState();
}

class _SmartAutoStopScreenState extends ConsumerState<SmartAutoStopScreen> {
  static const List<String> _virtualIfKeywords = <String>[
    'tun',
    'tap',
    'wintun',
    'sing-box',
    'singbox',
    'axiom',
    'clash',
    'mihomo',
    'tailscale',
    'wireguard',
    'zerotier',
    'utun',
    'ppp',
    'vethernet',
    'wsl',
    'hyper-v',
    'docker',
    'vmware',
    'vbox',
    'virtualbox',
    'loopback',
    'npcap',
  ];

  List<DetectedLanCandidate> _detectedLans = const <DetectedLanCandidate>[];

  @override
  void initState() {
    super.initState();
    unawaited(_refreshDetectedNetworks());
  }

  Future<void> _refreshDetectedNetworks() async {
    final candidates = <DetectedLanCandidate>[];
    final seenSubnets = <String>{};

    void addFromToken(String rawToken) {
      final token = rawToken.trim();
      if (token.isEmpty) return;
      final low = token.toLowerCase();
      if (low.startsWith('gateway:')) {
        final ipStr = token.substring(8).trim();
        final octets = _parsePrivateLanOctets(ipStr);
        if (octets != null) {
          final subnet = '${octets.$1}.${octets.$2}.${octets.$3}.0/24';
          if (seenSubnets.add(subnet)) {
            candidates.add(
              DetectedLanCandidate(
                subnetCidr: subnet,
                gatewayRule: 'gateway:$ipStr',
              ),
            );
          }
        }
        return;
      }
      final slashIdx = token.indexOf('/');
      final ipPart = slashIdx > 0 ? token.substring(0, slashIdx) : token;
      final octets = _parsePrivateLanOctets(ipPart);
      if (octets != null) {
        final subnet = slashIdx > 0
            ? token
            : '${octets.$1}.${octets.$2}.${octets.$3}.0/24';
        if (seenSubnets.add(subnet)) {
          candidates.add(
            DetectedLanCandidate(
              subnetCidr: subnet,
              gatewayRule: 'gateway:${octets.$1}.${octets.$2}.${octets.$3}.1',
            ),
          );
        }
      }
    }

    if (widget.onQuickDetectNetwork != null) {
      try {
        final externalResult = await widget.onQuickDetectNetwork!();
        if (externalResult is String) {
          for (final t in SmartAutoStopScreen.parseRuleTokens(externalResult)) {
            addFromToken(t);
          }
        } else if (externalResult is Iterable) {
          for (final item in externalResult) {
            if (item != null) addFromToken(item.toString());
          }
        } else if (externalResult is Map) {
          for (final val in externalResult.values) {
            if (val != null) addFromToken(val.toString());
          }
        }
      } catch (_) {}
    }

    if (candidates.isEmpty) {
      final fallback = await _detectLocalPhysicalLanCandidates();
      for (final c in fallback) {
        if (seenSubnets.add(c.subnetCidr)) {
          candidates.add(c);
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _detectedLans = candidates.take(2).toList(growable: false);
    });
  }

  static Future<List<DetectedLanCandidate>>
      _detectLocalPhysicalLanCandidates() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      final scored = <(int, DetectedLanCandidate)>[];
      final seen = <String>{};

      for (final iface in interfaces) {
        final lowName = iface.name.toLowerCase();
        if (_virtualIfKeywords.any(lowName.contains)) {
          continue;
        }
        for (final addr in iface.addresses) {
          if (addr.isLoopback || addr.isLinkLocal) continue;
          final octets = _parsePrivateLanOctets(addr.address);
          if (octets == null) continue;
          final subnet = '${octets.$1}.${octets.$2}.${octets.$3}.0/24';
          if (!seen.add(subnet)) continue;
          final priority = octets.$1 == 192
              ? 0
              : (octets.$1 == 10 ? 1 : 2);
          scored.add((
            priority,
            DetectedLanCandidate(
              subnetCidr: subnet,
              gatewayRule: 'gateway:${octets.$1}.${octets.$2}.${octets.$3}.1',
            ),
          ));
        }
      }

      scored.sort((a, b) => a.$1.compareTo(b.$1));
      return <DetectedLanCandidate>[for (final entry in scored) entry.$2];
    } catch (_) {
      return const <DetectedLanCandidate>[];
    }
  }

  static (int, int, int, int)? _parsePrivateLanOctets(String ip) {
    final parts = ip.trim().split('.');
    if (parts.length != 4) return null;
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    final c = int.tryParse(parts[2]);
    final d = int.tryParse(parts[3]);
    if (a == null || b == null || c == null || d == null) return null;
    if (a < 0 || a > 255 || b < 0 || b > 255 || c < 0 || c > 255 || d < 0 || d > 255) {
      return null;
    }
    final is192 = a == 192 && b == 168;
    final is10 = a == 10;
    // Exclude 172.19.0.x used by sing-box TUN virtual subnet.
    final is172 = a == 172 && b >= 16 && b <= 31 && !(b == 19 && c == 0);
    if (!is192 && !is10 && !is172) return null;
    return (a, b, c, d);
  }

  static String? _validateRuleToken(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return tr('Value cannot be empty');
    }
    if (trimmed.contains(',')) {
      return tr('Enter one rule at a time');
    }
    final low = trimmed.toLowerCase();
    if (low.startsWith('gateway:')) {
      final gwIp = trimmed.substring(8).trim();
      final parsed = InternetAddress.tryParse(gwIp);
      if (parsed == null) {
        return tr('Enter a valid gateway IP');
      }
      return null;
    }
    if (trimmed.contains('/')) {
      final parts = trimmed.split('/');
      if (parts.length != 2) return tr('Enter a valid CIDR subnet');
      final ip = InternetAddress.tryParse(parts[0].trim());
      final prefix = int.tryParse(parts[1].trim());
      final maxPrefix =
          ip?.type == InternetAddressType.IPv6 ? 128 : 32;
      if (ip == null || prefix == null || prefix < 1 || prefix > maxPrefix) {
        return tr('Enter a valid CIDR subnet');
      }
    }
    return null;
  }

  Future<void> _addRuleToken(
    BuildContext context, {
    required AppSettings settings,
    required AppStateNotifier notifier,
    required String newRule,
  }) async {
    final token = newRule.trim();
    if (token.isEmpty) return;
    final existing =
        SmartAutoStopScreen.parseRuleTokens(settings.smartAutoStopRules);
    final alreadyExists =
        existing.any((e) => e.toLowerCase() == token.toLowerCase());
    if (alreadyExists) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Rule already exists'))),
      );
      return;
    }
    HapticFeedback.selectionClick();
    final updated = <String>[...existing, token];
    await notifier.updateSettings(
      settings.copyWith(
        smartAutoStopRules: SmartAutoStopScreen.serializeRuleTokens(updated),
      ),
    );
  }

  Future<void> _removeRuleToken({
    required AppSettings settings,
    required AppStateNotifier notifier,
    required String targetRule,
  }) async {
    HapticFeedback.selectionClick();
    final existing =
        SmartAutoStopScreen.parseRuleTokens(settings.smartAutoStopRules);
    final remaining = existing
        .where((r) => r.toLowerCase() != targetRule.toLowerCase())
        .toList(growable: false);
    await notifier.updateSettings(
      settings.copyWith(
        smartAutoStopRules: SmartAutoStopScreen.serializeRuleTokens(remaining),
      ),
    );
  }

  Future<void> _showCustomRuleModal(
    BuildContext context, {
    required AppSettings settings,
    required AppStateNotifier notifier,
  }) async {
    final ctrl = TextEditingController();
    String? errorText;

    final added = await showAdaptiveModal<String>(
      context: context,
      desktopMaxWidth: 440,
      builder: (BuildContext ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final fieldBg = MifanSurfaceLevel.inset.colorOf(scheme);
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocal) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  16,
                  20,
                  MediaQuery.viewInsetsOf(ctx).bottom + 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      tr('Custom Rule'),
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 2,
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              controller: ctrl,
                              autofocus: true,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                              ),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                hintText:
                                    'gateway:192.168.5.1 / 192.168.5.0/24',
                                hintStyle: TextStyle(
                                  fontSize: 14,
                                  color: scheme.onSurfaceVariant
                                      .withValues(alpha: 0.65),
                                ),
                              ),
                              onChanged: (_) {
                                setLocal(() => errorText = null);
                              },
                              onSubmitted: (String raw) {
                                final err = _validateRuleToken(raw);
                                if (err != null) {
                                  setLocal(() => errorText = err);
                                  return;
                                }
                                Navigator.pop(ctx, raw.trim());
                              },
                            ),
                          ),
                          if (ctrl.text.isNotEmpty)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              color: scheme.onSurfaceVariant,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                ctrl.clear();
                                setLocal(() => errorText = null);
                              },
                            ),
                        ],
                      ),
                    ),
                    if (errorText != null) ...<Widget>[
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          errorText!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: scheme.error,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: Text(tr('Cancel')),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () {
                            final raw = ctrl.text.trim();
                            final err = _validateRuleToken(raw);
                            if (err != null) {
                              setLocal(() => errorText = err);
                              return;
                            }
                            Navigator.pop(ctx, raw);
                          },
                          child: Text(tr('Add')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (added != null && context.mounted) {
      await _addRuleToken(
        context,
        settings: settings,
        notifier: notifier,
        newRule: added,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final scheme = Theme.of(context).colorScheme;
    final rules =
        SmartAutoStopScreen.parseRuleTokens(settings.smartAutoStopRules);
    final lowerExisting = <String>{for (final r in rules) r.toLowerCase()};

    return SettingsSubscreenShell(
      title: tr('Smart Auto-Stop'),
      embedded: widget.embedded,
      children: <Widget>[
        // 1. Master toggles
        SettingsSection(
          children: <Widget>[
            SettingsSwitchRow(
              icon: Icons.wifi_protected_setup_rounded,
              title: tr('Smart Auto-Stop'),
              value: settings.smartAutoStopEnabled,
              onChanged: (bool v) => notifier.updateSettings(
                settings.copyWith(smartAutoStopEnabled: v),
              ),
            ),
            if (Platform.isAndroid)
              SettingsSwitchRow(
                icon: Icons.signal_cellular_alt_rounded,
                title: tr('Pause on Cellular'),
                value: settings.smartAutoStopOnCellular,
                onChanged: (bool v) => notifier.updateSettings(
                  settings.copyWith(smartAutoStopOnCellular: v),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),

        // 2. Quick Add (detected physical LAN subnet / gateway + custom entry)
        SettingsSection(
          title: tr('Quick Add'),
          children: <Widget>[
            for (final candidate in _detectedLans) ...<Widget>[
              SettingsNavRow(
                icon: Icons.router_outlined,
                title: tr('Add Current Subnet'),
                trailingValue: candidate.subnetCidr,
                showChevron: false,
                enabled: !lowerExisting
                    .contains(candidate.subnetCidr.toLowerCase()),
                onTap: () => _addRuleToken(
                  context,
                  settings: settings,
                  notifier: notifier,
                  newRule: candidate.subnetCidr,
                ),
              ),
              SettingsNavRow(
                icon: Icons.lan_outlined,
                title: tr('Add Gateway'),
                trailingValue: candidate.gatewayRule,
                showChevron: false,
                enabled: !lowerExisting
                    .contains(candidate.gatewayRule.toLowerCase()),
                onTap: () => _addRuleToken(
                  context,
                  settings: settings,
                  notifier: notifier,
                  newRule: candidate.gatewayRule,
                ),
              ),
            ],
            SettingsNavRow(
              icon: Icons.add_rounded,
              title: tr('Custom Rule'),
              showChevron: false,
              onTap: () => _showCustomRuleModal(
                context,
                settings: settings,
                notifier: notifier,
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // 3. Match Rules (compact single-row action when empty, zero empty-state prose boxes)
        SettingsSection(
          title: tr('Match Rules'),
          children: rules.isEmpty
              ? <Widget>[
                  SettingsNavRow(
                    icon: Icons.add_rounded,
                    title: tr('Add Rule'),
                    showChevron: false,
                    onTap: () => _showCustomRuleModal(
                      context,
                      settings: settings,
                      notifier: notifier,
                    ),
                  ),
                ]
              : <Widget>[
                  for (final rule in rules)
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 52),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                        child: Row(
                          children: <Widget>[
                            SizedBox(
                              width: 24,
                              child: Icon(
                                rule.toLowerCase().startsWith('gateway:')
                                    ? Icons.lan_outlined
                                    : Icons.router_outlined,
                                size: 20,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                rule,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: tr('Delete'),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 19,
                                color: scheme.onSurfaceVariant,
                              ),
                              onPressed: () => _removeRuleToken(
                                settings: settings,
                                notifier: notifier,
                                targetRule: rule,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
        ),
      ],
    );
  }
}
