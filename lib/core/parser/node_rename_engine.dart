import '../../models/proxy_node.dart';
import '../../models/subscription_group.dart';
import '../l10n/app_i18n.dart';

class NodeRenamePreviewItem {
  const NodeRenamePreviewItem({
    required this.originalName,
    required this.newName,
    required this.filteredOut,
    this.sourceName,
  });

  final String originalName;
  final String newName;
  final bool filteredOut;
  final String? sourceName;
}

/// Pure, deterministic offline node filtering, regex renaming (`$0..$9` + `{sub}`),
/// emoji stripping, source prefixing, and duplicate auto-numbering engine.
class NodeRenameEngine {
  static final RegExp _infoNodeRegex = RegExp(
    r'(remaining\s*traffic|traffic\s*left|available\s*traffic|data\s*left|plan\s*expir|expir(?:e|y|ation)|valid\s*until|next\s*reset|traffic\s*reset|reset\s*in|official\s*(?:site|website|channel)|backup\s*url|support\s*group|customer\s*service|update\s*subscription)',
    caseSensitive: false,
  );

  // Matches regional indicator pairs (country flags) and common decorative symbol/pictograph blocks.
  static final RegExp _emojiRegex = RegExp(
    r'[\u{1F1E6}-\u{1F1FF}]{2}|[\u{1F300}-\u{1FAFF}]|[\u{2600}-\u{27BF}]|\u{FE0F}|\u{200D}',
    unicode: true,
  );

  static RegExp? tryCompile(String pattern) {
    final trimmed = pattern.trim();
    if (trimmed.isEmpty) return null;
    try {
      return RegExp(trimmed, caseSensitive: false);
    } catch (_) {
      return null;
    }
  }

  /// Applies [config] + per-source [sourcesById] metadata to [nodes] non-destructively:
  /// - Preserves `rawName` (captured from original `name` on first pass).
  /// - Sets `hiddenByFilter: true` for filtered-out nodes instead of deleting them,
  ///   so clearing a filter restores nodes immediately offline.
  /// - leaves chained nodes (`isChained == true`) untouched unless explicitly renamed.
  static List<ProxyNode> applyToNodes({
    required List<ProxyNode> nodes,
    required GroupNamingConfig config,
    required Map<String, SubscriptionSource> sourcesById,
  }) {
    if (nodes.isEmpty) return nodes;

    final includeRe = tryCompile(config.includePattern);
    final excludeRe = tryCompile(config.excludePattern);
    final compiledRules = <(RegExp, String)>[];
    for (final rule in config.rules) {
      if (!rule.enabled) continue;
      final re = tryCompile(rule.pattern);
      if (re != null) {
        compiledRules.add((re, rule.replacement));
      }
    }

    final staged = <({ProxyNode node, String baseRaw, String candidate, bool filtered})>[];

    for (final n in nodes) {
      if (n.isChained) {
        staged.add((
          node: n,
          baseRaw: n.originalName,
          candidate: n.name,
          filtered: false,
        ));
        continue;
      }

      final raw = n.originalName;
      final src = n.sourceId != null ? sourcesById[n.sourceId] : null;
      final subName = src?.name.trim() ?? '';
      final prefix = src?.prefix ?? '';

      // 1. Filtering checks (evaluated against raw original name)
      bool filtered = false;
      final localizedInfoRe = AppI18n.nodeMatchers.infoNodeRegex;
      if (config.filterInfoNodes &&
          (_infoNodeRegex.hasMatch(raw) ||
              (localizedInfoRe != null && localizedInfoRe.hasMatch(raw)))) {
        filtered = true;
      }
      if (!filtered && excludeRe != null && excludeRe.hasMatch(raw)) {
        filtered = true;
      }
      if (!filtered && includeRe != null && !includeRe.hasMatch(raw)) {
        filtered = true;
      }

      // 2. Clean & Regex Rename pipeline
      var current = raw;
      if (config.stripEmoji) {
        current = current.replaceAll(_emojiRegex, '');
      }

      for (final (re, replacementTpl) in compiledRules) {
        current = current.replaceAllMapped(re, (m) {
          return _expandReplacement(replacementTpl, m, subName);
        });
      }

      current = current.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (current.isEmpty) {
        current = raw.trim().isEmpty ? n.server : raw.trim();
      }

      if (prefix.isNotEmpty && !current.startsWith(prefix)) {
        current = '$prefix$current';
      }

      staged.add((
        node: n,
        baseRaw: raw,
        candidate: current,
        filtered: filtered,
      ));
    }

    // 3. Duplicate / Group Auto-Numbering (only across non-filtered, non-chained active nodes)
    final finalNames = List<String>.filled(staged.length, '');
    if (config.autoNumberDuplicates) {
      final counts = <String, int>{};
      for (final item in staged) {
        if (!item.filtered && !item.node.isChained) {
          counts[item.candidate] = (counts[item.candidate] ?? 0) + 1;
        }
      }
      final seen = <String, int>{};
      for (int i = 0; i < staged.length; i++) {
        final item = staged[i];
        if (item.filtered || item.node.isChained) {
          finalNames[i] = item.candidate;
          continue;
        }
        final total = counts[item.candidate] ?? 1;
        if (total <= 1) {
          finalNames[i] = item.candidate;
        } else {
          final idx = (seen[item.candidate] ?? 0) + 1;
          seen[item.candidate] = idx;
          final padWidth = total >= 100 ? 3 : 2;
          final numStr = idx.toString().padLeft(padWidth, '0');
          finalNames[i] = '${item.candidate} $numStr';
        }
      }
    } else {
      for (int i = 0; i < staged.length; i++) {
        finalNames[i] = staged[i].candidate;
      }
    }

    return [
      for (int i = 0; i < staged.length; i++)
        staged[i].node.copyWith(
              rawName: staged[i].baseRaw,
              name: finalNames[i],
              hiddenByFilter: staged[i].filtered,
            ),
    ];
  }

  /// Generates live before -> after preview items for UI display without mutating state.
  static List<NodeRenamePreviewItem> preview({
    required List<ProxyNode> nodes,
    required GroupNamingConfig config,
    required Map<String, SubscriptionSource> sourcesById,
  }) {
    final transformed = applyToNodes(
      nodes: nodes,
      config: config,
      sourcesById: sourcesById,
    );
    return [
      for (int i = 0; i < transformed.length; i++)
        if (!transformed[i].isChained)
          NodeRenamePreviewItem(
            originalName: nodes[i].originalName,
            newName: transformed[i].name,
            filteredOut: transformed[i].hiddenByFilter,
            sourceName: nodes[i].sourceId != null
                ? sourcesById[nodes[i].sourceId]?.name
                : null,
          ),
    ];
  }

  static String _expandReplacement(
    String template,
    Match match,
    String subName,
  ) {
    var out = template.replaceAll('{sub}', subName);
    out = out.replaceAllMapped(RegExp(r'[\$\\](\d)'), ( tokenMatch) {
      final idx = int.tryParse(tokenMatch.group(1)!) ?? -1;
      if (idx < 0 || idx > match.groupCount) return '';
      return match.group(idx) ?? '';
    });
    return out;
  }
}
