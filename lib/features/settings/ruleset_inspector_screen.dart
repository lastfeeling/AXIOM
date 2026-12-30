import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../core/ffi/axiom_core_ffi.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/storage/ruleset_manager.dart';
import '../../core/utils/formatters.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/compact_search_field.dart';
import '../../ui/desktop_chrome.dart';
import '../../ui/icons/service_brand_icons.dart';
import 'settings_subscreens.dart';

class RuleSetInspectorScreen extends StatefulWidget {
  const RuleSetInspectorScreen({
    super.key,
    this.initialTag = 'geosite-openai',
    this.embedded = false,
  });

  final String initialTag;
  final bool embedded;

  @override
  State<RuleSetInspectorScreen> createState() => _RuleSetInspectorScreenState();
}

class _RuleSetInspectorScreenState extends State<RuleSetInspectorScreen> {
  static const int _pageStep = 200;

  late String _selectedTag;
  String? _resolvedPath;
  String _searchQuery = '';
  String _typeFilter = 'ALL';
  int _limit = _pageStep;
  SrsInspectResult? _result;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _selectedTag = widget.initialTag;
    _loadTag(_selectedTag, resetFilters: true);
  }

  Future<void> _loadTag(String tag, {bool resetFilters = false}) async {
    setState(() {
      _selectedTag = tag;
      _loading = true;
      if (resetFilters) {
        _typeFilter = 'ALL';
        _limit = _pageStep;
      }
    });
    final path = await RulesetManager.resolveTagFilePath(tag);
    if (!mounted || _selectedTag != tag) return;
    _resolvedPath = path;
    _refreshInspection();
  }

  void _refreshInspection() {
    final path = _resolvedPath;
    if (path == null || path.isEmpty) {
      setState(() {
        _loading = false;
        _result = SrsInspectResult(
          ok: false,
          error: tr('No matching rules'),
        );
      });
      return;
    }
    final res = AxiomCoreFfi.instance.inspectSrsFile(
      srsPath: path,
      searchQuery: _searchQuery,
      typeFilter: _typeFilter,
      offset: 0,
      limit: _limit,
    );
    setState(() {
      _loading = false;
      _result = res;
    });
  }

  Future<void> _openRuleSetPicker() async {
    final picked = await showAdaptiveModal<String>(
      context: context,
      desktopMaxWidth: 480,
      builder: (_) => _RuleSetTagPickerSheet(selectedTag: _selectedTag),
    );
    if (picked != null && picked != _selectedTag) {
      await _loadTag(picked, resetFilters: true);
    }
  }

  static String _shortBadgeForType(String ruleType) => switch (ruleType) {
        'DOMAIN-SUFFIX' => tr('Suffix'),
        'DOMAIN' => tr('Domain'),
        'DOMAIN-KEYWORD' => tr('Keyword'),
        'DOMAIN-REGEX' => tr('Regex'),
        'ADGUARD' => 'AdGuard',
        'IP-CIDR' => 'CIDR',
        _ => ruleType,
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final hPad = widget.embedded ? 24.0 : (isWide ? 24.0 : 16.0);
    final res = _result;
    final counts = res?.counts ?? const SrsRuleCounts();

    final filterSpecs = <(String, String, int)>[
      ('ALL', tr('All'), counts.total),
      if (counts.domainSuffix > 0)
        ('DOMAIN-SUFFIX', tr('Suffix'), counts.domainSuffix),
      if (counts.domain > 0) ('DOMAIN', tr('Domain'), counts.domain),
      if (counts.domainKeyword > 0)
        ('DOMAIN-KEYWORD', tr('Keyword'), counts.domainKeyword),
      if (counts.domainRegex > 0)
        ('DOMAIN-REGEX', tr('Regex'), counts.domainRegex),
      if (counts.adguard > 0) ('ADGUARD', 'AdGuard', counts.adguard),
      if (counts.ipCidr > 0) ('IP-CIDR', 'CIDR', counts.ipCidr),
    ];

    final trailingSummary = res != null && res.ok
        ? '${counts.total} · ${formatBytes(res.fileSize).replaceAll(' ', '')}'
        : null;

    final entries = res?.entries ?? const <SrsRuleEntry>[];
    final totalFiltered = res?.totalFiltered ?? 0;
    final hasMore =
        res != null && res.ok && entries.length < totalFiltered && _limit < 500;

    final content = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 10),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingsSection(
                      children: [
                        SettingsNavRow(
                          leading: ServiceBrandIcon.fromRule(
                            type: _selectedTag.startsWith('geoip-')
                                ? 'GEOIP'
                                : 'GEOSITE',
                            payload: _selectedTag,
                            target: '',
                            size: 26,
                          ),
                          title: _selectedTag,
                          trailingValue: trailingSummary,
                          onTap: _openRuleSetPicker,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    CompactSearchField(
                      hintText: tr('Search rules'),
                      value: _searchQuery,
                      onChanged: (v) {
                        _searchQuery = v;
                        _limit = _pageStep;
                        _refreshInspection();
                      },
                      onClear: () {
                        _searchQuery = '';
                        _limit = _pageStep;
                        _refreshInspection();
                      },
                    ),
                    if (filterSpecs.length > 1) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 34,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: filterSpecs.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 6),
                          itemBuilder: (_, idx) {
                            final item = filterSpecs[idx];
                            return CompactFilterPill(
                              label: '${item.$2} ${item.$3}',
                              selected: _typeFilter == item.$1,
                              onTap: () {
                                _typeFilter = item.$1;
                                _limit = _pageStep;
                                _refreshInspection();
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_loading)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 28),
                sliver: SliverToBoxAdapter(
                  child: SettingsSection(
                    children: [
                      SettingsNavRow(
                        icon: Icons.hourglass_top_rounded,
                        title: _selectedTag,
                        showChevron: false,
                      ),
                    ],
                  ),
                ),
              )
            else if (entries.isEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 28),
                sliver: SliverToBoxAdapter(
                  child: SettingsSection(
                    children: [
                      SettingsNavRow(
                        icon: Icons.search_off_rounded,
                        title: tr('No matching rules'),
                        showChevron: false,
                        onTap: _searchQuery.isNotEmpty
                            ? () {
                                _searchQuery = '';
                                _typeFilter = 'ALL';
                                _refreshInspection();
                              }
                            : null,
                      ),
                    ],
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 28),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    DecoratedSliver(
                      decoration: BoxDecoration(
                        color: MifanSurfaceLevel.card.colorOf(scheme),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      sliver: SliverList.builder(
                        itemCount: entries.length + (hasMore ? 1 : 0),
                        itemBuilder: (ctx, index) {
                          if (index == entries.length) {
                            return SettingsNavRow(
                              icon: Icons.expand_more_rounded,
                              title: tr('Load More'),
                              trailingValue:
                                  '${entries.length}/$totalFiltered',
                              showChevron: false,
                              onTap: () {
                                _limit = (_limit + _pageStep).clamp(1, 500);
                                _refreshInspection();
                              },
                            );
                          }

                          final entry = entries[index];
                          final isLast =
                              index == entries.length - 1 && !hasMore;
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                borderRadius: index == 0
                                    ? const BorderRadius.vertical(
                                        top: Radius.circular(20),
                                      )
                                    : (isLast
                                        ? const BorderRadius.vertical(
                                            bottom: Radius.circular(20),
                                          )
                                        : BorderRadius.zero),
                                onTap: () async {
                                  await Clipboard.setData(
                                    ClipboardData(text: entry.value),
                                  );
                                  if (!ctx.mounted) return;
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        '${tr('Copied')}: ${entry.value}',
                                      ),
                                      duration:
                                          const Duration(milliseconds: 1200),
                                    ),
                                  );
                                },
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(minHeight: 50),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        ServiceBrandIcon.fromRule(
                                          type: entry.type,
                                          payload: entry.value,
                                          target: '',
                                          size: 26,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Text(
                                            entry.value,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w500,
                                              color: scheme.onSurface,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: scheme.primary
                                                .withValues(alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            _shortBadgeForType(entry.type),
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
                                ),
                              ),
                              if (!isLast)
                                Divider(
                                  height: 0.6,
                                  thickness: 0.6,
                                  indent: 54,
                                  endIndent: 16,
                                  color:
                                      scheme.onSurface.withValues(alpha: 0.08),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );

    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DesktopSheetTopBar(title: tr('Inspect Rules')),
          Expanded(child: content),
        ],
      );
    }

    return Scaffold(
      backgroundColor: MifanSurfaceLevel.page.colorOf(scheme),
      appBar: AppBar(title: Text(tr('Inspect Rules'))),
      body: content,
    );
  }
}

class _RuleSetTagPickerSheet extends StatefulWidget {
  const _RuleSetTagPickerSheet({required this.selectedTag});

  final String selectedTag;

  @override
  State<_RuleSetTagPickerSheet> createState() => _RuleSetTagPickerSheetState();
}

class _RuleSetTagPickerSheetState extends State<_RuleSetTagPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final tags = RulesetManager.allRuleSetTags.where((t) {
      return q.isEmpty || t.toLowerCase().contains(q);
    }).toList();

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Rule Sets'),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 10),
            CompactSearchField(
              hintText: tr('Search rules'),
              value: _query,
              onChanged: (v) => setState(() => _query = v),
              onClear: () => setState(() => _query = ''),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: Material(
                color: MifanSurfaceLevel.card.colorOf(scheme),
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: tags.isEmpty
                    ? SettingsNavRow(
                        icon: Icons.search_off_rounded,
                        title: tr('No matching rules'),
                        showChevron: false,
                        onTap: () => setState(() => _query = ''),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: tags.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 0.6,
                          thickness: 0.6,
                          indent: 54,
                          endIndent: 16,
                          color: scheme.onSurface.withValues(alpha: 0.08),
                        ),
                        itemBuilder: (ctx, idx) {
                          final tag = tags[idx];
                          final isSelected = tag == widget.selectedTag;
                          return SettingsNavRow(
                            leading: ServiceBrandIcon.fromRule(
                              type:
                                  tag.startsWith('geoip-') ? 'GEOIP' : 'GEOSITE',
                              payload: tag,
                              target: '',
                              size: 26,
                            ),
                            title: tag,
                            showChevron: false,
                            trailingWidget: isSelected
                                ? Icon(
                                    Icons.check_rounded,
                                    size: 19,
                                    color: scheme.primary,
                                  )
                                : null,
                            onTap: () => Navigator.of(ctx).pop(tag),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
