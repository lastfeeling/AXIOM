import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_i18n.dart';
import '../routing_dns/routing_diagnostics_sheets.dart';
import 'settings_subscreens.dart';

/// Unified Network Diagnostics sub-screen combining Dual-Path DNS Comparison,
/// STUN UDP NAT Behavior Check, and Routing Rule Match Simulator.
class NetworkDiagnosticsScreen extends ConsumerStatefulWidget {
  const NetworkDiagnosticsScreen({
    super.key,
    this.embedded = false,
    this.initialTab = 0,
  });

  final bool embedded;
  final int initialTab;

  @override
  ConsumerState<NetworkDiagnosticsScreen> createState() =>
      _NetworkDiagnosticsScreenState();
}

class _NetworkDiagnosticsScreenState
    extends ConsumerState<NetworkDiagnosticsScreen> {
  late int _selectedTab = widget.initialTab.clamp(0, 2);

  @override
  Widget build(BuildContext context) {
    return SettingsSubscreenShell(
      title: tr('Diagnostics'),
      embedded: widget.embedded,
      children: [
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment<int>(
              value: 0,
              label: Text(
                tr('DNS Compare'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ButtonSegment<int>(
              value: 1,
              label: Text(
                tr('NAT Check'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ButtonSegment<int>(
              value: 2,
              label: Text(
                tr('Rule Tester'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          selected: {_selectedTab},
          onSelectionChanged: (selection) {
            setState(() => _selectedTab = selection.first);
          },
        ),
        const SizedBox(height: 16),
        Offstage(
          offstage: _selectedTab != 0,
          child: const DnsComparePanel(),
        ),
        Offstage(
          offstage: _selectedTab != 1,
          child: const StunNatCheckPanel(),
        ),
        Offstage(
          offstage: _selectedTab != 2,
          child: const RuleTesterPanel(),
        ),
      ],
    );
  }
}
