import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/adapter/singbox_adapter.dart';
import '../../core/l10n/app_i18n.dart';
import '../../models/routing_config.dart';
import '../../models/telemetry.dart';
import '../../ui/compact_search_field.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

class PerAppProxyScreen extends ConsumerStatefulWidget {
  const PerAppProxyScreen({super.key});

  /// Curated package IDs for common mainland China everyday apps (messaging,
  /// payments, banking, short video, shopping, maps, travel, cloud, work)
  /// that benefit from bypassing Android VPN TUN directly.
  static const Set<String> domesticBypassPackages = <String>{
    // Messaging & Social
    'com.tencent.mm',
    'com.tencent.mobileqq',
    'com.tencent.tim',
    'com.sina.weibo',
    'com.xingin.xhs',
    'com.zhihu.android',
    'com.douban.frodo',
    'com.baidu.tieba',
    'com.coolapk.market',
    // Short Video, Streaming & Music
    'com.ss.android.ugc.aweme',
    'com.ss.android.ugc.aweme.lite',
    'com.smile.gifmaker',
    'com.kuaishou.nebula',
    'tv.danmaku.bili',
    'com.bilibili.app.in',
    'com.qiyi.video',
    'com.tencent.qqlive',
    'com.youku.phone',
    'com.hunantv.imgo.activity',
    'com.netease.cloudmusic',
    'com.tencent.qqmusic',
    'com.kugou.android',
    'cn.kuwo.player',
    'com.ximalaya.ting.android',
    // Payments & Banking
    'com.eg.android.AlipayGphone',
    'com.unionpay',
    'com.icbc',
    'cmb.pb',
    'com.chinamworld.main',
    'com.android.bankabc',
    'com.chinamworld.bocmbci',
    'com.yitong.mbank.psbc',
    'com.bankcomm.Bankcomm',
    'com.pingan.paces.ccms',
    'com.ecitic.bank.mobile',
    'com.spdbccc.app',
    'com.cib.cibmb',
    'com.cebbank.mobile.cemb',
    // Shopping, Local Life & Delivery
    'com.taobao.taobao',
    'com.taobao.idlefish',
    'com.tmall.wireless',
    'com.jingdong.app.mall',
    'com.xunmeng.pinduoduo',
    'com.sankuai.meituan',
    'me.ele',
    'com.dianping.v1',
    'com.achievo.vipshop',
    'com.sf.activity',
    'com.cainiao.wireless',
    // Maps, Ride-Hailing & Travel
    'com.autonavi.minimap',
    'com.baidu.BaiduMap',
    'com.tencent.map',
    'com.sdu.didi.psnger',
    'com.MobileTicket',
    'ctrip.android.view',
    'com.Qunar',
    'com.taobao.trip',
    'com.umetrip.android.msky.app',
    // Work, Cloud, Reading & Smart Home
    'com.alibaba.android.rimet',
    'com.ss.android.lark',
    'com.tencent.wework',
    'com.tencent.wemeet.app',
    'cn.wps.moffice_eng',
    'com.baidu.netdisk',
    'com.alicloud.databox',
    'com.quark.browser',
    'com.UCMobile',
    'com.baidu.searchbox',
    'com.dragon.read',
    'com.tencent.weread',
    'com.xiaomi.smarthome',
    'com.huawei.health',
  };

  /// Filters installed package names against [domesticBypassPackages].
  static List<String> matchDomesticBypassPackages(
    Iterable<InstalledAppInfo> installedApps,
  ) {
    return installedApps
        .where((a) => domesticBypassPackages.contains(a.packageName))
        .map((a) => a.packageName)
        .toList(growable: false);
  }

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
    final scheme = Theme.of(context).colorScheme;
    final perApp = ui.data.routing.perAppConfig;
    final selectedSet = perApp.packages.toSet();

    final filtered = _apps.where((app) {
      if (!_showSystemApps &&
          app.isSystemApp &&
          !selectedSet.contains(app.packageName)) {
        return false;
      }
      if (_query.trim().isEmpty) return true;
      final q = _query.trim().toLowerCase();
      return app.label.toLowerCase().contains(q) ||
          app.packageName.toLowerCase().contains(q);
    }).toList()
      ..sort((a, b) {
        final aSel = selectedSet.contains(a.packageName) ? 0 : 1;
        final bSel = selectedSet.contains(b.packageName) ? 0 : 1;
        if (aSel != bSel) return aSel.compareTo(bSel);
        return a.label.toLowerCase().compareTo(b.label.toLowerCase());
      });

    void togglePackage(String pkg, bool enabled) {
      final next = {...selectedSet};
      if (enabled) {
        next.add(pkg);
      } else {
        next.remove(pkg);
      }
      notifier.updateRouting(
        ui.data.routing.copyWith(
          perAppConfig: perApp.copyWith(packages: next.toList()),
        ),
      );
    }

    final matchedDomestic =
        PerAppProxyScreen.matchDomesticBypassPackages(_apps);
    final allDomesticBypassed = perApp.mode == PerAppProxyMode.bypassSelected &&
        matchedDomestic.isNotEmpty &&
        matchedDomestic.every(selectedSet.contains);

    void toggleDomesticPreset() {
      if (matchedDomestic.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('No preset domestic apps found'))),
        );
        return;
      }
      if (allDomesticBypassed) {
        final next = {...selectedSet}..removeAll(matchedDomestic);
        notifier.updateRouting(
          ui.data.routing.copyWith(
            perAppConfig: perApp.copyWith(packages: next.toList()),
          ),
        );
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              trArgs(
                'Removed {count} preset domestic apps',
                {'count': matchedDomestic.length},
              ),
            ),
          ),
        );
        return;
      }
      final next = {...selectedSet, ...matchedDomestic};
      notifier.updateRouting(
        ui.data.routing.copyWith(
          perAppConfig: perApp.copyWith(
            mode: PerAppProxyMode.bypassSelected,
            packages: next.toList(),
          ),
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            trArgs(
              'Applied {count} domestic apps to bypass',
              {'count': matchedDomestic.length},
            ),
          ),
        ),
      );
    }

    return LiquidGlassBackdrop(
      enabled: ui.data.settings.liquidGlassEnabled,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(tr('Per-App Proxy')),
          actions: [
            if (selectedSet.isNotEmpty)
              TextButton(
                onPressed: () => notifier.updateRouting(
                  ui.data.routing.copyWith(
                    perAppConfig: perApp.copyWith(packages: const []),
                  ),
                ),
                child: Text(tr('Clear')),
              ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                  child: Column(
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<PerAppProxyMode>(
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(
                              value: PerAppProxyMode.off,
                              label: Text(tr('Off')),
                            ),
                            ButtonSegment(
                              value: PerAppProxyMode.allowSelected,
                              label: Text(tr('Proxy Only')),
                            ),
                            ButtonSegment(
                              value: PerAppProxyMode.bypassSelected,
                              label: Text(tr('Bypass')),
                            ),
                          ],
                          selected: {perApp.mode},
                          onSelectionChanged: (s) => notifier.updateRouting(
                            ui.data.routing.copyWith(
                              perAppConfig: perApp.copyWith(mode: s.first),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: CompactSearchField(
                              hintText: tr('Search apps'),
                              value: _query,
                              onChanged: (v) => setState(() => _query = v),
                              onClear: () => setState(() => _query = ''),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 36,
                            child: CompactFilterPill(
                              label: tr('System Apps'),
                              selected: _showSystemApps,
                              onTap: () => setState(
                                () => _showSystemApps = !_showSystemApps,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (!_loading &&
                          perApp.mode != PerAppProxyMode.allowSelected) ...[
                        const SizedBox(height: 8),
                        Material(
                          color: allDomesticBypassed
                              ? scheme.primary.withValues(alpha: 0.12)
                              : MifanSurfaceLevel.card.colorOf(scheme),
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: toggleDomesticPreset,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      allDomesticBypassed
                                          ? Icons.check_circle_rounded
                                          : Icons.bolt_rounded,
                                      size: 19,
                                      color: allDomesticBypassed
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        tr('Bypass Domestic Apps'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                          color: allDomesticBypassed
                                              ? scheme.primary
                                              : scheme.onSurface,
                                        ),
                                      ),
                                    ),
                                    if (matchedDomestic.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: scheme.primary.withValues(
                                            alpha: 0.12,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          allDomesticBypassed
                                              ? '${tr('Applied')} · ${matchedDomestic.length}'
                                              : '${matchedDomestic.length}',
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
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : filtered.isEmpty
                          ? Center(
                              child: Text(
                                tr('No matching apps'),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          : Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                              child: Material(
                                color: MifanSurfaceLevel.card.colorOf(scheme),
                                borderRadius: BorderRadius.circular(20),
                                clipBehavior: Clip.antiAlias,
                                child: ListView.separated(
                                  itemCount: filtered.length,
                                  separatorBuilder: (_, _) => Divider(
                                    height: 0.6,
                                    thickness: 0.6,
                                    indent: 58,
                                    endIndent: 16,
                                    color: scheme.onSurface
                                        .withValues(alpha: 0.08),
                                  ),
                                  itemBuilder: (context, idx) {
                                    final app = filtered[idx];
                                    final checked =
                                        selectedSet.contains(app.packageName);
                                    return InkWell(
                                      onTap: () => togglePackage(
                                        app.packageName,
                                        !checked,
                                      ),
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minHeight: 54,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            8,
                                            10,
                                            8,
                                          ),
                                          child: Row(
                                            children: [
                                              ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                child: app.iconBytes != null
                                                    ? Image.memory(
                                                        app.iconBytes!,
                                                        width: 30,
                                                        height: 30,
                                                      )
                                                    : Container(
                                                        width: 30,
                                                        height: 30,
                                                        color: MifanSurfaceLevel
                                                            .block
                                                            .colorOf(scheme),
                                                        child: Icon(
                                                          Icons.apps_rounded,
                                                          size: 18,
                                                          color: scheme
                                                              .onSurfaceVariant,
                                                        ),
                                                      ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      app.label,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 14.5,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                      ),
                                                    ),
                                                    Text(
                                                      app.packageName,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 11.5,
                                                        color: scheme
                                                            .onSurfaceVariant,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Transform.scale(
                                                scale: 0.82,
                                                child: Switch(
                                                  value: checked,
                                                  onChanged: (v) =>
                                                      togglePackage(
                                                    app.packageName,
                                                    v,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
