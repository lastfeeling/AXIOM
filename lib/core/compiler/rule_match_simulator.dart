import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../ffi/axiom_core_ffi.dart';
import '../l10n/app_i18n.dart';
import 'singbox_config_compiler.dart';

class RuleSimulationResult {
  const RuleSimulationResult({
    required this.normalizedTarget,
    required this.targetKind,
    required this.port,
    required this.network,
    required this.action,
    required this.matchedRuleTitle,
    required this.matchedDetail,
    required this.outboundLabel,
    required this.dnsLabel,
    this.staticHostIps = const [],
  });

  /// Cleaned domain, IP, process, or package name evaluated.
  final String normalizedTarget;

  /// `'domain'`, `'ip'`, `'process'`, or `'package'`.
  final String targetKind;
  final int port;
  final String network;
  final RuleActionType action;
  final String matchedRuleTitle;
  final String matchedDetail;
  final String outboundLabel;
  final String dnsLabel;
  final List<String> staticHostIps;
}

/// Evaluates AXIOM's exact DNS & route rule precedence chain offline in <1ms
/// for both Node Mode (Custom Hosts -> Custom Rules -> Per-App -> QUIC Guard ->
/// 32 Built-in Categories -> Preset Base -> Final Fallback) and Full Profile Mode.
class RuleMatchSimulator {
  static RuleSimulationResult simulate({
    required String rawInput,
    required RoutingAndDnsConfig routing,
    required SubscriptionGroup activeGroup,
    required List<ProxyNode> allNodes,
    required String activeNodeDisplayName,
    TailscaleConfig tailscale = const TailscaleConfig(),
    int? portOverride,
    String network = 'tcp',
    bool isAndroid = false,
    Map<String, String>? rulesetPathsByTag,
  }) {
    final parsed = _parseInput(rawInput, portOverride: portOverride);
    final normNetwork = network.toLowerCase().trim() == 'udp' ? 'udp' : 'tcp';
    final byId = {for (final n in allNodes) n.id: n};

    // 1. Check Custom Static Hosts (for domain targets)
    final hostIps = <String>[];
    if (parsed.kind == 'domain') {
      for (final h in routing.customHosts) {
        if (!h.enabled) continue;
        if (h.domain.trim().toLowerCase() == parsed.value) {
          for (final ip in h.ipList) {
            if (!hostIps.contains(ip)) hostIps.add(ip);
          }
        }
      }
    }

    String computeDnsForAction(RuleActionType action) {
      if (parsed.kind != 'domain') {
        return tr('Not Applicable (Direct IP / Process)');
      }
      if (hostIps.isNotEmpty) {
        return '${tr('Static Hosts')} (${hostIps.join(', ')})';
      }
      if (action == RuleActionType.reject) {
        return tr('DNS Rejected');
      }
      if (action == RuleActionType.direct) {
        return '${tr('Direct DNS')} (${routing.directDnsServer})';
      }
      if (_domainMatchesSuffixList(
        parsed.value,
        SingBoxConfigCompiler.fakeIpDirectBypassSuffixes,
      )) {
        return '${tr('Direct DNS')} (${routing.directDnsServer})';
      }
      if (routing.dnsMode == DnsMode.fakeIp) {
        return 'FakeIP (${routing.fakeIpIpv4Range})';
      }
      return '${tr('Remote DNS')} (${routing.remoteDnsServer})';
    }

    String outboundForAction(RuleActionType action, {String? targetNodeId}) {
      return switch (action) {
        RuleActionType.direct => tr('Direct'),
        RuleActionType.reject => tr('Block'),
        RuleActionType.proxy => activeNodeDisplayName,
        RuleActionType.specificNode =>
          (targetNodeId != null ? byId[targetNodeId]?.name : null) ??
              activeNodeDisplayName,
      };
    }

    RuleSimulationResult buildResult({
      required RuleActionType action,
      required String ruleTitle,
      required String detail,
      String? customOutbound,
      String? targetNodeId,
    }) {
      return RuleSimulationResult(
        normalizedTarget: parsed.value,
        targetKind: parsed.kind,
        port: parsed.port,
        network: normNetwork.toUpperCase(),
        action: action,
        matchedRuleTitle: ruleTitle,
        matchedDetail: detail,
        outboundLabel:
            customOutbound ?? outboundForAction(action, targetNodeId: targetNodeId),
        dnsLabel: computeDnsForAction(action),
        staticHostIps: hostIps,
      );
    }

    // 2. Android Per-App Proxy tunnel filter
    if (isAndroid &&
        parsed.kind == 'package' &&
        routing.perAppConfig.mode != PerAppProxyMode.off &&
        routing.perAppConfig.packages.isNotEmpty) {
      final inSet = routing.perAppConfig.packages
          .any((p) => p.toLowerCase() == parsed.value.toLowerCase());
      if (routing.perAppConfig.mode == PerAppProxyMode.bypassSelected && inSet) {
        return buildResult(
          action: RuleActionType.direct,
          ruleTitle: tr('Per-App Proxy'),
          detail: '${tr('Bypass')} · ${parsed.value}',
        );
      }
      if (routing.perAppConfig.mode == PerAppProxyMode.allowSelected && !inSet) {
        return buildResult(
          action: RuleActionType.direct,
          ruleTitle: tr('Per-App Proxy'),
          detail: '${tr('Excluded')} · ${parsed.value}',
        );
      }
    }

    // 3. Always-first Tailscale Mesh / Remote Subnets & Private LAN guard
    final effectiveIp = parsed.ip ??
        (hostIps.isNotEmpty ? InternetAddress.tryParse(hostIps.first) : null);
    if (tailscale.enabled) {
      final tsCidrs = <String>[
        ...TailscaleConfig.kMeshIpv4Cidrs,
        ...TailscaleConfig.kMeshIpv6Cidrs,
        ...tailscale.normalizedExtraSubnetCidrs,
      ];
      if (effectiveIp != null &&
          tsCidrs.any((c) => ipMatchesCidr(effectiveIp, c))) {
        return RuleSimulationResult(
          normalizedTarget: parsed.value,
          targetKind: parsed.kind,
          port: parsed.port,
          network: normNetwork.toUpperCase(),
          action: RuleActionType.proxy,
          matchedRuleTitle: 'Tailscale',
          matchedDetail: effectiveIp.address,
          outboundLabel: 'Tailscale (${TailscaleConfig.kEndpointTag})',
          dnsLabel: parsed.kind == 'domain'
              ? 'MagicDNS (${TailscaleConfig.kDnsServerTag})'
              : tr('Not Applicable (Direct IP / Process)'),
          staticHostIps: hostIps,
        );
      }
      if (parsed.kind == 'domain' &&
          _domainMatchesSuffixList(
            parsed.value,
            tailscale.normalizedMagicDnsSuffixes,
          )) {
        return RuleSimulationResult(
          normalizedTarget: parsed.value,
          targetKind: parsed.kind,
          port: parsed.port,
          network: normNetwork.toUpperCase(),
          action: RuleActionType.proxy,
          matchedRuleTitle: 'Tailscale MagicDNS',
          matchedDetail: parsed.value,
          outboundLabel: 'Tailscale (${TailscaleConfig.kEndpointTag})',
          dnsLabel: 'MagicDNS (${TailscaleConfig.kDnsServerTag})',
          staticHostIps: hostIps,
        );
      }
    }
    final hasTsExit =
        tailscale.enabled && tailscale.normalizedExitNode.isNotEmpty;
    if ((!hasTsExit || tailscale.exitNodeAllowLanAccess) &&
        effectiveIp != null &&
        _isPrivateOrLoopbackIp(effectiveIp)) {
      return buildResult(
        action: RuleActionType.direct,
        ruleTitle: tr('Private LAN'),
        detail: effectiveIp.address,
      );
    }

    // 4. Full Profile Mode branch (honoring `applyCustomRulesToFullProfile`)
    if (activeGroup.isFullProfile &&
        activeGroup.rawContent != null &&
        activeGroup.rawContent!.trim().isNotEmpty) {
      if (routing.applyCustomRulesToFullProfile) {
        final customHit = _matchCustomRules(
          parsed: parsed,
          effectiveIp: effectiveIp,
          customRules: routing.customRules,
        );
        if (customHit != null) {
          return buildResult(
            action: customHit.action,
            ruleTitle: tr('Custom Rules'),
            detail: '${customHit.matchType.displayName} · ${customHit.value}',
            targetNodeId: customHit.targetNodeId,
          );
        }
      }

      if (routing.blockQuic && normNetwork == 'udp' && parsed.port == 443) {
        if (!_isDomesticDomainOrIp(
          parsed.value,
          effectiveIp,
          network: normNetwork,
          port: parsed.port,
          rulesetPathsByTag: rulesetPathsByTag,
        )) {
          return buildResult(
            action: RuleActionType.reject,
            ruleTitle: tr('Block QUIC'),
            detail: 'UDP 443',
          );
        }
      }

      final fullHit = _simulateFullProfile(
        parsed: parsed,
        effectiveIp: effectiveIp,
        group: activeGroup,
        network: normNetwork,
        rulesetPathsByTag: rulesetPathsByTag,
      );
      if (fullHit != null) {
        return buildResult(
          action: fullHit.action,
          ruleTitle: fullHit.ruleTitle,
          detail: fullHit.detail,
          customOutbound: fullHit.outboundLabel,
        );
      }
    }

    // 5. Node Mode: User Custom Rules (highest priority)
    final customHit = _matchCustomRules(
      parsed: parsed,
      effectiveIp: effectiveIp,
      customRules: routing.customRules,
      network: normNetwork,
      rulesetPathsByTag: rulesetPathsByTag,
    );
    if (customHit != null) {
      return buildResult(
        action: customHit.action,
        ruleTitle: tr('Custom Rules'),
        detail: '${customHit.matchType.displayName} · ${customHit.value}',
        targetNodeId: customHit.targetNodeId,
      );
    }

    // 6. Block QUIC (UDP 443) for non-domestic traffic
    if (routing.blockQuic &&
        routing.preset != RoutingPreset.directAll &&
        normNetwork == 'udp' &&
        parsed.port == 443) {
      if (routing.preset == RoutingPreset.globalProxy ||
          !_isDomesticDomainOrIp(
            parsed.value,
            effectiveIp,
            network: normNetwork,
            port: parsed.port,
            rulesetPathsByTag: rulesetPathsByTag,
          )) {
        return buildResult(
          action: RuleActionType.reject,
          ruleTitle: tr('Block QUIC'),
          detail: 'UDP 443',
        );
      }
    }

    // 7. Domestic HTTPDNS bypass guard
    final builtIns = routing.effectiveBuiltInPolicies;
    final hasDomesticDirect = routing.preset != RoutingPreset.globalProxy &&
        builtIns.any(
          (p) =>
              p.enabled &&
              p.category == BuiltInRuleCategory.domesticMedia &&
              p.action == RuleActionType.direct,
        );
    if (hasDomesticDirect &&
        parsed.kind == 'domain' &&
        SingBoxConfigCompiler.domesticHttpDnsDomains.contains(parsed.value)) {
      return buildResult(
        action: RuleActionType.direct,
        ruleTitle: tr('Regional Direct Services'),
        detail: 'HTTPDNS · ${parsed.value}',
      );
    }

    // 8. Built-in 32 Routing Categories in exact enum precedence order
    for (final policy in builtIns) {
      if (!policy.enabled) continue;
      final isAlwaysHonored = policy.category == BuiltInRuleCategory.adBlock ||
          policy.category == BuiltInRuleCategory.privateLan ||
          policy.category == BuiltInRuleCategory.btPtDirect;
      final hasSpecificNode = policy.action == RuleActionType.specificNode &&
          policy.targetNodeId != null &&
          byId.containsKey(policy.targetNodeId);
      if (!isAlwaysHonored &&
          !hasSpecificNode &&
          (routing.preset == RoutingPreset.globalProxy ||
              routing.preset == RoutingPreset.directAll)) {
        continue;
      }

      final catMatch = _matchBuiltInCategory(
        category: policy.category,
        parsed: parsed,
        effectiveIp: effectiveIp,
        network: normNetwork,
        rulesetPathsByTag: rulesetPathsByTag,
      );
      if (catMatch != null) {
        return buildResult(
          action: policy.action,
          ruleTitle: policy.category.title,
          detail: catMatch,
          targetNodeId: policy.targetNodeId,
        );
      }
    }

    // 9. Routing Preset Base (`geosite-cn` / `geoip-cn` vs `geosite-geolocation-!cn`)
    switch (routing.preset) {
      case RoutingPreset.bypassLanAndCn:
        if (_isDomesticDomainOrIp(
          parsed.value,
          effectiveIp,
          network: normNetwork,
          port: parsed.port,
          rulesetPathsByTag: rulesetPathsByTag,
        )) {
          return buildResult(
            action: RuleActionType.direct,
            ruleTitle: tr('Rule'),
            detail: parsed.kind == 'ip' ? 'geoip-cn' : 'geosite-cn',
          );
        }
      case RoutingPreset.gfwOnly:
        if (parsed.kind == 'domain' &&
            !_isDomesticDomainOrIp(
              parsed.value,
              effectiveIp,
              network: normNetwork,
              port: parsed.port,
              rulesetPathsByTag: rulesetPathsByTag,
            ) &&
            _matchesGlobalNonCnDomain(
              parsed.value,
              port: parsed.port,
              network: normNetwork,
              rulesetPathsByTag: rulesetPathsByTag,
            )) {
          return buildResult(
            action: RuleActionType.proxy,
            ruleTitle: tr('Selective'),
            detail: 'geosite-geolocation-!cn',
          );
        }
      case RoutingPreset.globalProxy:
      case RoutingPreset.directAll:
        break;
    }

    // 10. Final Fallback (`route.final`)
    final finalAction = routing.effectiveFinalAction;
    return buildResult(
      action: finalAction,
      ruleTitle: tr('Final Fallback'),
      detail: routing.preset.shortName,
      targetNodeId: routing.finalTargetNodeId,
    );
  }

  static ({String kind, String value, int port, InternetAddress? ip})
      _parseInput(String rawInput, {int? portOverride}) {
    var s = rawInput.trim();
    int? extractedPort;

    if (s.contains('://')) {
      final uri = Uri.tryParse(s);
      if (uri != null && uri.host.isNotEmpty) {
        s = uri.host;
        if (uri.hasPort) extractedPort = uri.port;
        extractedPort ??= uri.scheme.toLowerCase() == 'http' ? 80 : 443;
      }
    }

    // Strip path if user pasted `example.com/foo/bar` without scheme
    final slashIdx = s.indexOf('/');
    if (slashIdx > 0 && !RegExp(r'^[\da-fA-F:.]+/\d+$').hasMatch(s)) {
      s = s.substring(0, slashIdx);
    }

    // Bracketed IPv6 `[2001:db8::1]:443`
    if (s.startsWith('[')) {
      final end = s.indexOf(']');
      if (end > 0) {
        final rest = s.substring(end + 1);
        if (rest.startsWith(':')) {
          extractedPort ??= int.tryParse(rest.substring(1));
        }
        s = s.substring(1, end);
      }
    } else if (s.contains(':') && !s.contains('::')) {
      final parts = s.split(':');
      if (parts.length == 2) {
        final maybePort = int.tryParse(parts[1]);
        if (maybePort != null && maybePort >= 1 && maybePort <= 65535) {
          s = parts[0];
          extractedPort ??= maybePort;
        }
      }
    }

    final port = (portOverride != null && portOverride >= 1 && portOverride <= 65535)
        ? portOverride
        : (extractedPort ?? 443);

    // Strip Windows path if user pasted `C:\Program Files\App\chrome.exe`
    if (s.contains('\\')) {
      s = s.split('\\').last;
    }

    final ip = InternetAddress.tryParse(s);
    if (ip != null) {
      return (kind: 'ip', value: ip.address, port: port, ip: ip);
    }

    if (s.toLowerCase().endsWith('.exe')) {
      return (kind: 'process', value: s, port: port, ip: null);
    }

    final low = s.toLowerCase();
    final segs = low.split('.');
    const pkgRoots = <String>{
      'com',
      'org',
      'net',
      'io',
      'app',
      'me',
      'tv',
      'tw',
      'uz',
      'it',
      'cn',
      'jp',
      'de',
      'uk',
      'dev',
    };
    if (segs.length >= 3 && pkgRoots.contains(segs.first)) {
      return (kind: 'package', value: low, port: port, ip: null);
    }

    final cleanDom =
        low.endsWith('.') ? low.substring(0, low.length - 1) : low;
    return (kind: 'domain', value: cleanDom, port: port, ip: null);
  }

  static CustomRouteRule? _matchCustomRules({
    required ({String kind, String value, int port, InternetAddress? ip}) parsed,
    required InternetAddress? effectiveIp,
    required List<CustomRouteRule> customRules,
    String network = 'tcp',
    Map<String, String>? rulesetPathsByTag,
  }) {
    for (final rule in customRules) {
      if (!rule.enabled) continue;
      final val = rule.value.trim();
      if (val.isEmpty) continue;
      final lowVal = val.toLowerCase();

      switch (rule.matchType) {
        case RuleMatchType.domainFull:
          if (parsed.kind == 'domain' && parsed.value == lowVal) return rule;
        case RuleMatchType.domainSuffix:
          final suf = lowVal.startsWith('.') ? lowVal.substring(1) : lowVal;
          if (parsed.kind == 'domain' &&
              (parsed.value == suf || parsed.value.endsWith('.$suf'))) {
            return rule;
          }
        case RuleMatchType.domainKeyword:
          if (parsed.kind == 'domain' && parsed.value.contains(lowVal)) {
            return rule;
          }
        case RuleMatchType.domainRegex:
          if (parsed.kind == 'domain') {
            try {
              if (RegExp(val).hasMatch(parsed.value)) return rule;
            } catch (_) {}
          }
        case RuleMatchType.ipCidr:
          if (effectiveIp != null && ipMatchesCidr(effectiveIp, val)) {
            return rule;
          }
        case RuleMatchType.port:
          if (_portMatchesSpec(parsed.port, val)) return rule;
        case RuleMatchType.processName:
          final normProc = lowVal.split(RegExp(r'[/\\]')).last;
          if (parsed.value.toLowerCase() == normProc) return rule;
        case RuleMatchType.packageName:
          if (parsed.value.toLowerCase() == lowVal) return rule;
        case RuleMatchType.geoSite:
          final key = lowVal.replaceFirst('geosite-', '');
          final srsHit = AxiomCoreFfi.instance.matchFirstSrsTag(
            tags: ['geosite-$key'],
            kind: parsed.kind,
            target: parsed.value,
            ip: effectiveIp?.address ?? '',
            port: parsed.port,
            network: network,
            rulesetPathsByTag: rulesetPathsByTag,
          );
          if (srsHit.evaluated) {
            if (srsHit.matchedTag != null) return rule;
            continue;
          }
          if (key == 'cn' && _isDomesticDomainOrIp(parsed.value, null)) {
            return rule;
          }
          for (final cat in BuiltInRuleCategory.values) {
            if (cat.ruleSetTags.contains('geosite-$key') &&
                _matchBuiltInCategory(
                      category: cat,
                      parsed: parsed,
                      effectiveIp: null,
                    ) !=
                    null) {
              return rule;
            }
          }
        case RuleMatchType.geoIp:
          final key = lowVal.replaceFirst('geoip-', '');
          if (effectiveIp != null) {
            if ((key == 'private' || key == 'lan') &&
                _isPrivateOrLoopbackIp(effectiveIp)) {
              return rule;
            }
            final srsHit = AxiomCoreFfi.instance.matchFirstSrsTag(
              tags: ['geoip-$key'],
              kind: 'ip',
              target: effectiveIp.address,
              ip: effectiveIp.address,
              port: parsed.port,
              network: network,
              rulesetPathsByTag: rulesetPathsByTag,
            );
            if (srsHit.evaluated) {
              if (srsHit.matchedTag != null) return rule;
              continue;
            }
            if (key == 'telegram' &&
                SingBoxConfigCompiler.telegramCidrs
                    .any((c) => ipMatchesCidr(effectiveIp, c))) {
              return rule;
            }
            if (key == 'cn' && _isDomesticDomainOrIp('', effectiveIp)) {
              return rule;
            }
          }
      }
    }
    return null;
  }

  static ({
    RuleActionType action,
    String ruleTitle,
    String detail,
    String outboundLabel,
  })? _simulateFullProfile({
    required ({String kind, String value, int port, InternetAddress? ip}) parsed,
    required InternetAddress? effectiveIp,
    required SubscriptionGroup group,
    String network = 'tcp',
    Map<String, String>? rulesetPathsByTag,
  }) {
    final raw = group.rawContent?.trim() ?? '';
    if (raw.isEmpty) return null;

    if (group.rawFormat == RawProfileFormat.singBoxJson || raw.startsWith('{')) {
      return _simulateSingBoxProfile(
        parsed,
        effectiveIp,
        raw,
        group,
        network: network,
        rulesetPathsByTag: rulesetPathsByTag,
      );
    }
    return _simulateClashYamlProfile(
      parsed,
      effectiveIp,
      raw,
      group,
      network: network,
      rulesetPathsByTag: rulesetPathsByTag,
    );
  }

  static ({
    RuleActionType action,
    String ruleTitle,
    String detail,
    String outboundLabel,
  })? _simulateClashYamlProfile(
    ({String kind, String value, int port, InternetAddress? ip}) parsed,
    InternetAddress? effectiveIp,
    String yamlText,
    SubscriptionGroup group, {
    String network = 'tcp',
    Map<String, String>? rulesetPathsByTag,
  }) {
    final dynamic doc;
    try {
      doc = loadYaml(yamlText);
    } catch (_) {
      return null;
    }
    if (doc is! YamlMap) return null;

    final groupSelections = <String, String>{};
    final rawGroups = doc['proxy-groups'];
    if (rawGroups is YamlList) {
      for (final g in rawGroups) {
        if (g is! YamlMap) continue;
        final gName = g['name']?.toString().trim() ?? '';
        if (gName.isEmpty) continue;
        final override = group.selectedGroupOverrides[gName];
        if (override != null && override.isNotEmpty) {
          groupSelections[gName] = override;
        } else if (g['proxies'] is YamlList &&
            (g['proxies'] as YamlList).isNotEmpty) {
          groupSelections[gName] =
              (g['proxies'] as YamlList).first.toString().trim();
        }
      }
    }

    (RuleActionType, String) resolveTargetDisplay(String rawTarget) {
      var cur = rawTarget.trim();
      final chain = <String>[cur];
      final visited = <String>{cur};
      while (groupSelections.containsKey(cur)) {
        final next = groupSelections[cur]!;
        if (!visited.add(next)) break;
        chain.add(next);
        cur = next;
      }
      final upper = cur.toUpperCase();
      if (upper == 'DIRECT') {
        return (RuleActionType.direct, tr('Direct'));
      }
      if (upper == 'REJECT' || upper == 'REJECT-DROP') {
        return (RuleActionType.reject, tr('Block'));
      }
      final label =
          chain.length >= 2 ? '${chain.first} -> ${chain.last}' : chain.first;
      return (RuleActionType.proxy, label);
    }

    final inlineRuleProviders = <String, List<Map<String, dynamic>>>{};
    final rawInline = doc['x-axiom-rule-providers'];
    if (rawInline is YamlMap) {
      for (final e in rawInline.entries) {
        if (e.value is YamlList) {
          inlineRuleProviders[e.key.toString().toLowerCase()] = [
            for (final item in e.value as YamlList)
              if (item is YamlMap)
                Map<String, dynamic>.from(
                  item.map((k, v) => MapEntry(k.toString(), v)),
                ),
          ];
        }
      }
    }

    final rawRules = doc['rules'];
    if (rawRules is! YamlList) return null;

    for (final rawRule in rawRules) {
      final line = rawRule?.toString().trim() ?? '';
      if (line.isEmpty || line.startsWith('#')) continue;
      final parts = line.split(',').map((e) => e.trim()).toList();
      if (parts.length < 2) continue;
      final rType = parts[0].toUpperCase();
      if (rType == 'MATCH' || rType == 'FINAL') {
        final resolved = resolveTargetDisplay(parts[1]);
        return (
          action: resolved.$1,
          ruleTitle: 'MATCH',
          detail: parts[1],
          outboundLabel: resolved.$2,
        );
      }
      if (parts.length < 3) continue;
      final payload = parts[1];
      final lowPayload = payload.toLowerCase();
      final target = parts[2];

      bool hit = false;
      switch (rType) {
        case 'DOMAIN':
          hit = parsed.kind == 'domain' && parsed.value == lowPayload;
        case 'DOMAIN-SUFFIX':
          final suf =
              lowPayload.startsWith('.') ? lowPayload.substring(1) : lowPayload;
          hit = parsed.kind == 'domain' &&
              (parsed.value == suf || parsed.value.endsWith('.$suf'));
        case 'DOMAIN-KEYWORD':
          hit = parsed.kind == 'domain' && parsed.value.contains(lowPayload);
        case 'DOMAIN-REGEX':
          if (parsed.kind == 'domain') {
            try {
              hit = RegExp(payload).hasMatch(parsed.value);
            } catch (_) {}
          }
        case 'IP-CIDR':
        case 'IP-CIDR6':
          hit = effectiveIp != null && ipMatchesCidr(effectiveIp, payload);
        case 'DST-PORT':
          hit = _portMatchesSpec(parsed.port, payload);
        case 'PROCESS-NAME':
          hit = parsed.value.toLowerCase() == lowPayload;
        case 'PACKAGE-NAME':
          hit = parsed.value.toLowerCase() == lowPayload;
        case 'GEOIP':
          if (effectiveIp != null) {
            if (lowPayload == 'lan' || lowPayload == 'private') {
              hit = _isPrivateOrLoopbackIp(effectiveIp);
            } else {
              final srsHit = AxiomCoreFfi.instance.matchFirstSrsTag(
                tags: ['geoip-$lowPayload'],
                kind: 'ip',
                target: effectiveIp.address,
                ip: effectiveIp.address,
                port: parsed.port,
                network: network,
                rulesetPathsByTag: rulesetPathsByTag,
              );
              if (srsHit.evaluated) {
                hit = srsHit.matchedTag != null;
              } else if (lowPayload == 'telegram') {
                hit = SingBoxConfigCompiler.telegramCidrs
                    .any((c) => ipMatchesCidr(effectiveIp, c));
              } else if (lowPayload == 'cn') {
                hit = _isDomesticDomainOrIp('', effectiveIp);
              }
            }
          }
        case 'GEOSITE':
          final srsHit = AxiomCoreFfi.instance.matchFirstSrsTag(
            tags: ['geosite-$lowPayload'],
            kind: parsed.kind,
            target: parsed.value,
            ip: effectiveIp?.address ?? '',
            port: parsed.port,
            network: network,
            rulesetPathsByTag: rulesetPathsByTag,
          );
          if (srsHit.evaluated) {
            hit = srsHit.matchedTag != null;
          } else if (lowPayload == 'cn') {
            hit = _isDomesticDomainOrIp(parsed.value, null);
          } else {
            hit = _matchKeywordToCategories(lowPayload, parsed, effectiveIp);
          }
        case 'RULE-SET':
          final inlineMaps = inlineRuleProviders[lowPayload];
          if (inlineMaps != null) {
            hit = inlineMaps.any(
              (m) => _matchesSingBoxRuleMap(m, parsed, effectiveIp),
            );
          } else if (lowPayload == 'cn' ||
              lowPayload == 'china' ||
              lowPayload == 'chinadomain' ||
              lowPayload == 'cncidr' ||
              lowPayload == 'direct') {
            hit = _isDomesticDomainOrIp(parsed.value, effectiveIp);
          } else {
            hit = _matchKeywordToCategories(lowPayload, parsed, effectiveIp);
          }
      }

      if (hit) {
        final resolved = resolveTargetDisplay(target);
        return (
          action: resolved.$1,
          ruleTitle: rType,
          detail: '$payload -> $target',
          outboundLabel: resolved.$2,
        );
      }
    }
    return null;
  }

  static ({
    RuleActionType action,
    String ruleTitle,
    String detail,
    String outboundLabel,
  })? _simulateSingBoxProfile(
    ({String kind, String value, int port, InternetAddress? ip}) parsed,
    InternetAddress? effectiveIp,
    String rawJson,
    SubscriptionGroup group, {
    String network = 'tcp',
    Map<String, String>? rulesetPathsByTag,
  }) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    final route = decoded['route'];
    if (route is! Map) return null;

    (RuleActionType, String) resolveSbOut(String tag) {
      final low = tag.toLowerCase();
      if (low == 'direct') return (RuleActionType.direct, tr('Direct'));
      if (low == 'block' || low == 'reject') {
        return (RuleActionType.reject, tr('Block'));
      }
      final override = group.selectedGroupOverrides[tag];
      if (override != null && override.isNotEmpty) {
        return (RuleActionType.proxy, '$tag -> $override');
      }
      return (RuleActionType.proxy, tag);
    }

    if (route['rules'] is List) {
      for (final item in route['rules'] as List) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final act = map['action']?.toString();
        if (act == 'sniff' || act == 'hijack-dns') continue;
        if (_matchesSingBoxRuleMap(
          map,
          parsed,
          effectiveIp,
          network: network,
          rulesetPathsByTag: rulesetPathsByTag,
        )) {
          if (act == 'reject') {
            return (
              action: RuleActionType.reject,
              ruleTitle: 'sing-box Rule',
              detail: 'reject',
              outboundLabel: tr('Block'),
            );
          }
          final outTag = map['outbound']?.toString() ?? 'proxy';
          final resolved = resolveSbOut(outTag);
          return (
            action: resolved.$1,
            ruleTitle: 'sing-box Rule',
            detail: outTag,
            outboundLabel: resolved.$2,
          );
        }
      }
    }

    final finalTag = route['final']?.toString() ?? 'proxy';
    final resolved = resolveSbOut(finalTag);
    return (
      action: resolved.$1,
      ruleTitle: tr('Final Fallback'),
      detail: finalTag,
      outboundLabel: resolved.$2,
    );
  }

  static bool _matchesSingBoxRuleMap(
    Map<String, dynamic> m,
    ({String kind, String value, int port, InternetAddress? ip}) parsed,
    InternetAddress? effectiveIp, {
    String network = 'tcp',
    Map<String, String>? rulesetPathsByTag,
  }) {
    bool hasCondition = false;

    List<String> strList(dynamic raw) {
      if (raw is List) return raw.map((e) => e.toString()).toList();
      if (raw is String) return [raw];
      return const [];
    }

    final ruleSets = strList(m['rule_set']);
    if (ruleSets.isNotEmpty) {
      hasCondition = true;
      final srsHit = AxiomCoreFfi.instance.matchFirstSrsTag(
        tags: ruleSets,
        kind: parsed.kind,
        target: parsed.value,
        ip: effectiveIp?.address ?? '',
        port: parsed.port,
        network: network,
        rulesetPathsByTag: rulesetPathsByTag,
      );
      if (srsHit.evaluated) {
        if (srsHit.matchedTag == null) return false;
      } else {
        final anyFallback = ruleSets.any(
          (tag) => _matchKeywordToCategories(
            tag.toLowerCase(),
            parsed,
            effectiveIp,
          ),
        );
        if (!anyFallback) return false;
      }
    }

    if (m['ip_is_private'] == true) {
      hasCondition = true;
      if (effectiveIp == null || !_isPrivateOrLoopbackIp(effectiveIp)) {
        return false;
      }
    }

    final domains = strList(m['domain']);
    final suffixes = strList(m['domain_suffix']);
    final keywords = strList(m['domain_keyword']);
    final regexes = strList(m['domain_regex']);
    if (domains.isNotEmpty ||
        suffixes.isNotEmpty ||
        keywords.isNotEmpty ||
        regexes.isNotEmpty) {
      hasCondition = true;
      if (parsed.kind != 'domain') return false;
      final domHit = domains.any((d) => parsed.value == d.toLowerCase()) ||
          _domainMatchesSuffixList(parsed.value, suffixes) ||
          keywords.any((k) => parsed.value.contains(k.toLowerCase())) ||
          regexes.any((rx) {
            try {
              return RegExp(rx).hasMatch(parsed.value);
            } catch (_) {
              return false;
            }
          });
      if (!domHit) return false;
    }

    final cidrs = strList(m['ip_cidr']);
    if (cidrs.isNotEmpty) {
      hasCondition = true;
      if (effectiveIp == null ||
          !cidrs.any((c) => ipMatchesCidr(effectiveIp, c))) {
        return false;
      }
    }

    final ports = strList(m['port']);
    final portRanges = strList(m['port_range']);
    if (ports.isNotEmpty || portRanges.isNotEmpty) {
      hasCondition = true;
      final portHit = ports.any((p) => int.tryParse(p) == parsed.port) ||
          portRanges.any((pr) => _portMatchesSpec(parsed.port, pr));
      if (!portHit) return false;
    }

    final procs = strList(m['process_name']);
    if (procs.isNotEmpty) {
      hasCondition = true;
      if (!procs.any((p) => p.toLowerCase() == parsed.value.toLowerCase())) {
        return false;
      }
    }

    final pkgs = strList(m['package_name']);
    if (pkgs.isNotEmpty) {
      hasCondition = true;
      if (!pkgs.any((p) => p.toLowerCase() == parsed.value.toLowerCase())) {
        return false;
      }
    }

    return hasCondition;
  }

  static bool _matchKeywordToCategories(
    String lowName,
    ({String kind, String value, int port, InternetAddress? ip}) parsed,
    InternetAddress? effectiveIp,
  ) {
    for (final cat in BuiltInRuleCategory.values) {
      final matchesTag = cat.ruleSetTags.any(
        (t) =>
            t.replaceFirst('geosite-', '').replaceFirst('geoip-', '') ==
                lowName ||
            lowName.contains(
              t.replaceFirst('geosite-', '').replaceFirst('geoip-', ''),
            ),
      );
      if (matchesTag &&
          _matchBuiltInCategory(
                category: cat,
                parsed: parsed,
                effectiveIp: effectiveIp,
              ) !=
              null) {
        return true;
      }
    }
    return false;
  }

  static String? _matchBuiltInCategory({
    required BuiltInRuleCategory category,
    required ({String kind, String value, int port, InternetAddress? ip}) parsed,
    required InternetAddress? effectiveIp,
    String network = 'tcp',
    Map<String, String>? rulesetPathsByTag,
  }) {
    // 1. Inline compiler rules emitted alongside `.srs` tags in `SingBoxConfigCompiler`
    if (category == BuiltInRuleCategory.telegram) {
      if (effectiveIp != null &&
          SingBoxConfigCompiler.telegramCidrs
              .any((c) => ipMatchesCidr(effectiveIp, c))) {
        return 'geoip-telegram';
      }
      if (parsed.kind == 'package' &&
          SingBoxConfigCompiler.telegramAndroidPackages
              .contains(parsed.value)) {
        return parsed.value;
      }
    }

    if (category == BuiltInRuleCategory.privateLan) {
      if (effectiveIp != null && _isPrivateOrLoopbackIp(effectiveIp)) {
        return 'geoip-private';
      }
      if (parsed.kind == 'domain' &&
          (!parsed.value.contains('.') ||
              _domainMatchesSuffixList(
                parsed.value,
                const ['local', 'lan', 'home.arpa', 'internal', 'localhost'],
              ))) {
        return 'geosite-private';
      }
    }

    if (category == BuiltInRuleCategory.domesticMedia &&
        parsed.kind == 'domain' &&
        _domainMatchesSuffixList(
          parsed.value,
          SingBoxConfigCompiler.domesticMediaExtraSuffixes,
        )) {
      return parsed.value;
    }

    // 2. Authentic binary `.srs` Succinct Trie & IPSet evaluation via Rust `axiom_core`
    final srsHit = AxiomCoreFfi.instance.matchFirstSrsTag(
      tags: category.ruleSetTags,
      kind: parsed.kind,
      target: parsed.value,
      ip: effectiveIp?.address ?? '',
      port: parsed.port,
      network: network,
      rulesetPathsByTag: rulesetPathsByTag,
    );
    if (srsHit.evaluated) {
      return srsHit.matchedTag;
    }

    // 3. Heuristic fallback when running in mock environments without `.srs` files
    if (category == BuiltInRuleCategory.google && effectiveIp != null) {
      if (ipMatchesCidr(effectiveIp, '8.8.8.8/32') ||
          ipMatchesCidr(effectiveIp, '8.8.4.4/32')) {
        return 'geoip-google';
      }
    }

    if (category == BuiltInRuleCategory.cloudflareAndScholar &&
        effectiveIp != null) {
      if (ipMatchesCidr(effectiveIp, '1.1.1.1/32') ||
          ipMatchesCidr(effectiveIp, '1.0.0.1/32') ||
          ipMatchesCidr(effectiveIp, '104.16.0.0/12')) {
        return 'geoip-cloudflare';
      }
    }

    if (parsed.kind != 'domain') return null;
    final suffixes = _categoryDomainSuffixes[category];
    if (suffixes != null) {
      for (final suf in suffixes) {
        if (parsed.value == suf || parsed.value.endsWith('.$suf')) {
          return suf;
        }
      }
    }
    return null;
  }

  static bool _isDomesticDomainOrIp(
    String domain,
    InternetAddress? ip, {
    String network = 'tcp',
    int port = 443,
    Map<String, String>? rulesetPathsByTag,
  }) {
    if (domain.isNotEmpty) {
      if (domain == 'cn' || domain.endsWith('.cn')) return true;
      if (_domainMatchesSuffixList(
        domain,
        SingBoxConfigCompiler.domesticMediaExtraSuffixes,
      )) {
        return true;
      }
      if (SingBoxConfigCompiler.domesticHttpDnsDomains.contains(domain)) {
        return true;
      }
    }

    final srsHit = AxiomCoreFfi.instance.matchFirstSrsTag(
      tags: [
        if (domain.isNotEmpty) 'geosite-cn',
        if (domain.isNotEmpty) ...BuiltInRuleCategory.domesticMedia.ruleSetTags,
        if (ip != null) 'geoip-cn',
      ],
      kind: domain.isNotEmpty ? 'domain' : 'ip',
      target: domain.isNotEmpty ? domain : (ip?.address ?? ''),
      ip: ip?.address ?? '',
      port: port,
      network: network,
      rulesetPathsByTag: rulesetPathsByTag,
    );
    if (srsHit.evaluated) {
      return srsHit.matchedTag != null;
    }

    if (ip != null) {
      return _cnSampleCidrs.any((c) => ipMatchesCidr(ip, c));
    }
    if (domain.isEmpty) return false;
    final domesticList =
        _categoryDomainSuffixes[BuiltInRuleCategory.domesticMedia]!;
    return _domainMatchesSuffixList(domain, domesticList);
  }

  static bool _matchesGlobalNonCnDomain(
    String domain, {
    int port = 443,
    String network = 'tcp',
    Map<String, String>? rulesetPathsByTag,
  }) {
    final srsHit = AxiomCoreFfi.instance.matchFirstSrsTag(
      tags: const ['geosite-geolocation-!cn', 'geosite-gfw'],
      kind: 'domain',
      target: domain,
      port: port,
      network: network,
      rulesetPathsByTag: rulesetPathsByTag,
    );
    if (srsHit.evaluated) {
      return srsHit.matchedTag != null;
    }
    return _looksLikeGlobalDomain(domain);
  }

  static bool _looksLikeGlobalDomain(String domain) {
    if (!domain.contains('.')) return false;
    if (domain.endsWith('.cn') ||
        domain.endsWith('.local') ||
        domain.endsWith('.lan')) {
      return false;
    }
    return true;
  }

  static bool _domainMatchesSuffixList(String domain, List<String> suffixes) {
    for (final raw in suffixes) {
      final s = raw.startsWith('.') ? raw.substring(1).toLowerCase() : raw.toLowerCase();
      if (s.isNotEmpty && (domain == s || domain.endsWith('.$s'))) {
        return true;
      }
    }
    return false;
  }

  static bool _portMatchesSpec(int port, String spec) {
    for (final part in spec.split(RegExp(r'[,;]+'))) {
      final s = part.trim();
      if (s.isEmpty) continue;
      final single = int.tryParse(s);
      if (single != null) {
        if (single == port) return true;
        continue;
      }
      final sep = s.contains(':') ? ':' : (s.contains('-') ? '-' : '');
      if (sep.isNotEmpty) {
        final bounds = s.split(sep);
        if (bounds.length == 2) {
          final lo = int.tryParse(bounds[0].trim());
          final hi = int.tryParse(bounds[1].trim());
          if (lo != null && hi != null && port >= lo && port <= hi) {
            return true;
          }
        }
      }
    }
    return false;
  }

  static bool _isPrivateOrLoopbackIp(InternetAddress ip) {
    if (ip.isLoopback || ip.isLinkLocal) return true;
    final bytes = ip.rawAddress;
    if (bytes.length == 4) {
      final b0 = bytes[0];
      final b1 = bytes[1];
      if (b0 == 10 || b0 == 127 || b0 == 0) return true;
      if (b0 == 172 && b1 >= 16 && b1 <= 31) return true;
      if (b0 == 192 && b1 == 168) return true;
      if (b0 == 100 && b1 >= 64 && b1 <= 127) return true;
      if (b0 == 169 && b1 == 254) return true;
      return false;
    }
    if (bytes.length == 16) {
      // fc00::/7 (Unique Local) or fe80::/10 (Link-local)
      if ((bytes[0] & 0xFE) == 0xFC) return true;
      if (bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80) return true;
    }
    return false;
  }

  /// Exact RFC IPv4 & IPv6 bitmask CIDR matcher.
  static bool ipMatchesCidr(InternetAddress ip, String rawCidr) {
    final trimmed = rawCidr.trim();
    if (trimmed.isEmpty) return false;
    final slashIdx = trimmed.indexOf('/');
    final hostPart = slashIdx >= 0 ? trimmed.substring(0, slashIdx) : trimmed;
    final netIp = InternetAddress.tryParse(hostPart);
    if (netIp == null || netIp.type != ip.type) return false;

    final ipBytes = ip.rawAddress;
    final netBytes = netIp.rawAddress;
    final maxBits = ipBytes.length * 8;
    final prefixBits = slashIdx >= 0
        ? (int.tryParse(trimmed.substring(slashIdx + 1)) ?? maxBits)
            .clamp(0, maxBits)
        : maxBits;

    final fullBytes = prefixBits ~/ 8;
    for (int i = 0; i < fullBytes; i++) {
      if (ipBytes[i] != netBytes[i]) return false;
    }
    final remBits = prefixBits % 8;
    if (remBits > 0) {
      final mask = (0xFF << (8 - remBits)) & 0xFF;
      if ((ipBytes[fullBytes] & mask) != (netBytes[fullBytes] & mask)) {
        return false;
      }
    }
    return true;
  }

  static const List<String> _cnSampleCidrs = <String>[
    '114.114.114.0/24',
    '223.5.5.0/24',
    '223.6.6.0/24',
    '119.29.29.0/24',
    '180.76.76.0/24',
    '1.0.1.0/24',
    '36.0.0.0/8',
    '39.96.0.0/11',
    '42.80.0.0/12',
    '58.16.0.0/12',
    '60.0.0.0/11',
    '110.0.0.0/9',
    '111.0.0.0/8',
    '112.0.0.0/9',
    '113.0.0.0/9',
    '116.0.0.0/8',
    '117.0.0.0/8',
    '118.0.0.0/9',
    '120.0.0.0/9',
    '121.0.0.0/10',
    '122.0.0.0/9',
    '123.0.0.0/9',
    '124.0.0.0/9',
    '125.0.0.0/9',
    '183.0.0.0/8',
    '202.96.0.0/12',
    '218.0.0.0/9',
    '220.160.0.0/11',
    '221.0.0.0/10',
    '222.0.0.0/9',
  ];

  static const Map<BuiltInRuleCategory, List<String>> _categoryDomainSuffixes =
      <BuiltInRuleCategory, List<String>>{
    BuiltInRuleCategory.adBlock: [
      'doubleclick.net',
      'googlesyndication.com',
      'googleadservices.com',
      'adservice.google.com',
      'app-measurement.com',
      'adsrvr.org',
      'taboola.com',
      'outbrain.com',
      'umeng.com',
      'umengcloud.com',
    ],
    BuiltInRuleCategory.btPtDirect: [
      'openbittorrent.com',
      'opentrackr.org',
      'm-team.cc',
      'hdchina.org',
      'pterclub.com',
      'audiences.me',
    ],
    BuiltInRuleCategory.openai: [
      'openai.com',
      'chatgpt.com',
      'oaistatic.com',
      'oaiusercontent.com',
      'sora.com',
      'chat.com',
    ],
    BuiltInRuleCategory.anthropic: [
      'anthropic.com',
      'claude.ai',
      'claudeusercontent.com',
    ],
    BuiltInRuleCategory.gemini: [
      'gemini.google.com',
      'aistudio.google.com',
      'generativelanguage.googleapis.com',
      'makersuite.google.com',
      'notebooklm.google.com',
      'deepmind.google',
    ],
    BuiltInRuleCategory.xaiPerplexityCursor: [
      'x.ai',
      'grok.com',
      'perplexity.ai',
      'pplx.ai',
      'cursor.sh',
      'cursor.com',
      'cursorapi.com',
    ],
    BuiltInRuleCategory.aiServices: [
      'meta.ai',
      'poe.com',
      'huggingface.co',
      'hf.co',
      'midjourney.com',
      'coze.com',
      'mistral.ai',
      'groq.com',
      'openrouter.ai',
      'replicate.com',
    ],
    BuiltInRuleCategory.telegram: SingBoxConfigCompiler.telegramDomains,
    BuiltInRuleCategory.discord: [
      'discord.com',
      'discordapp.com',
      'discordapp.net',
      'discord.gg',
      'discord.media',
    ],
    BuiltInRuleCategory.twitterSocial: [
      'x.com',
      'twitter.com',
      'twimg.com',
      't.co',
      'reddit.com',
      'redd.it',
      'redditmedia.com',
      'redditstatic.com',
    ],
    BuiltInRuleCategory.metaSocial: [
      'facebook.com',
      'fb.com',
      'fbcdn.net',
      'instagram.com',
      'cdninstagram.com',
      'whatsapp.com',
      'whatsapp.net',
      'messenger.com',
    ],
    BuiltInRuleCategory.lineAndOtherSocial: [
      'line.me',
      'line-scdn.net',
      'naver.jp',
      'threads.net',
      'pinterest.com',
      'pinimg.com',
      'tumblr.com',
      'mastodon.social',
      'bsky.app',
    ],
    BuiltInRuleCategory.youtube: [
      'youtube.com',
      'youtu.be',
      'googlevideo.com',
      'ytimg.com',
      'youtube-nocookie.com',
      'youtubemusic.com',
    ],
    BuiltInRuleCategory.netflix: [
      'netflix.com',
      'nflxvideo.net',
      'nflximg.net',
      'nflxso.net',
      'nflxext.com',
      'fast.com',
    ],
    BuiltInRuleCategory.disneyAndHbo: [
      'disneyplus.com',
      'disney-plus.net',
      'bamgrid.com',
      'dssott.com',
      'max.com',
      'hbomax.com',
      'hbo.com',
      'primevideo.com',
      'aiv-cdn.net',
    ],
    BuiltInRuleCategory.spotifyAndTwitch: [
      'spotify.com',
      'scdn.co',
      'spotifycdn.com',
      'twitch.tv',
      'ttvnw.net',
      'jtvnw.net',
    ],
    BuiltInRuleCategory.tiktok: [
      'tiktok.com',
      'tiktokv.com',
      'tiktokcdn.com',
      'tiktokcdn-us.com',
      'byteoversea.com',
      'musical.ly',
    ],
    BuiltInRuleCategory.acgAndBahamut: [
      'pixiv.net',
      'pximg.net',
      'fanbox.cc',
      'gamer.com.tw',
      'bahamut.com.tw',
      'nicovideo.jp',
      'nimg.jp',
      'dlsite.com',
    ],
    BuiltInRuleCategory.githubDev: [
      'github.com',
      'githubusercontent.com',
      'githubassets.com',
      'github.io',
      'gitlab.com',
      'docker.com',
      'docker.io',
      'jetbrains.com',
      'npmjs.org',
      'pypi.org',
      'crates.io',
      'pub.dev',
      'stackoverflow.com',
      'vercel.app',
    ],
    BuiltInRuleCategory.googleCn: [
      'google.cn',
      'gstatic.cn',
      'googleapis.cn',
      'dl.google.com',
      'update.googleapis.com',
    ],
    BuiltInRuleCategory.google: [
      'google.com',
      'googleapis.com',
      'gstatic.com',
      'gmail.com',
      'googleusercontent.com',
      '1e100.net',
      'ggpht.com',
      'android.com',
    ],
    BuiltInRuleCategory.cloudflareAndScholar: [
      'cloudflare.com',
      'workers.dev',
      'pages.dev',
      'scholar.google.com',
      'arxiv.org',
      'ieee.org',
      'doi.org',
      'springer.com',
      'nature.com',
      'sciencedirect.com',
    ],
    BuiltInRuleCategory.appleCn: [
      'apple.com.cn',
      'icloud.com.cn',
      'mzstatic.com',
      'ls.apple.com',
      'appldnld.apple.com',
    ],
    BuiltInRuleCategory.appleGlobal: [
      'apple.com',
      'icloud.com',
      'me.com',
      'cdn-apple.com',
    ],
    BuiltInRuleCategory.microsoftCn: [
      'microsoft.com.cn',
      'windowsupdate.com',
      'delivery.mp.microsoft.com',
      's-microsoft.com',
    ],
    BuiltInRuleCategory.microsoftGlobal: [
      'microsoft.com',
      'live.com',
      'office.com',
      'office365.com',
      'bing.com',
      'onedrive.com',
      'msn.com',
      'azure.com',
    ],
    BuiltInRuleCategory.gameDownloads: [
      'steamcontent.com',
      'dl.steam.clngaa.com',
      'st.dl.eccdnx.com',
      'epicgames-download1.akamaized.net',
    ],
    BuiltInRuleCategory.steamAndGames: [
      'steampowered.com',
      'steamcommunity.com',
      'steamstatic.com',
      'epicgames.com',
      'unrealengine.com',
      'playstation.com',
      'playstation.net',
      'nintendo.com',
      'xbox.com',
      'xboxlive.com',
      'riotgames.com',
      'blizzard.com',
      'battle.net',
      'ea.com',
      'ubisoft.com',
    ],
    BuiltInRuleCategory.financeAndCrypto: [
      'paypal.com',
      'paypalobjects.com',
      'stripe.com',
      'wise.com',
      'binance.com',
      'bnbstatic.com',
      'okx.com',
      'coinbase.com',
      'kraken.com',
    ],
    BuiltInRuleCategory.amazonAndSpeedtest: [
      'amazon.com',
      'amazonaws.com',
      'cloudfront.net',
      'speedtest.net',
      'ooklaserver.net',
    ],
    BuiltInRuleCategory.domesticMedia: [
      'douyin.com',
      'iesdouyin.com',
      'douyinpic.com',
      'douyinvod.com',
      'snssdk.com',
      'pstatp.com',
      'byteimg.com',
      'bytedance.com',
      'bytedtos.com',
      'byteeffecttos.com',
      'bdxiguapic.com',
      'toutiao.com',
      'bilibili.com',
      'bilivideo.com',
      'hdslb.com',
      'biliapi.net',
      'qq.com',
      'wechat.com',
      'myqcloud.com',
      'gtimg.cn',
      'taobao.com',
      'tmall.com',
      'alicdn.com',
      'alipay.com',
      'aliyun.com',
      'alibabacloud.com',
      'jd.com',
      '360buyimg.com',
      'baidu.com',
      'bdstatic.com',
      '163.com',
      '126.com',
      '126.net',
      'xiaohongshu.com',
      'xhscdn.com',
      'meituan.com',
      'dianping.com',
      'weibo.com',
      'sinaimg.cn',
      'zhihu.com',
      'zhimg.com',
      'iqiyi.com',
      'youku.com',
      'kuaishou.com',
      'xiaomi.com',
      'mi.com',
      'huawei.com',
    ],
  };
}
