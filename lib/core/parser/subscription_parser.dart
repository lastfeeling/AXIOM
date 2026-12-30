import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../models/proxy_node.dart';
import '../../models/subscription_group.dart';
import '../ffi/axiom_core_ffi.dart';
import '../l10n/app_i18n.dart';
import '../utils/formatters.dart';
import 'clash_provider_resolver.dart';
import 'clash_yaml_parser.dart';
import 'singbox_json_parser.dart';
import 'uri_parser.dart';

class ParsedImportResult {
  const ParsedImportResult({
    required this.nodes,
    required this.rawFormat,
    required this.isFullProfileCapable,
    this.rawContent,
  });

  final List<ProxyNode> nodes;
  final RawProfileFormat rawFormat;
  final bool isFullProfileCapable;
  final String? rawContent;
}

class FetchedSubscription {
  const FetchedSubscription({
    required this.parsed,
    this.trafficInfo,
    this.suggestedName,
  });

  final ParsedImportResult parsed;
  final SubscriptionTrafficInfo? trafficInfo;
  final String? suggestedName;
}

/// Auto-detects and parses sing-box JSON, Clash YAML, plain share URIs, or Base64 subscriptions.
class SubscriptionParser {
  static ParsedImportResult parseContent(
    String rawText, {
    String groupId = 'default',
  }) {
    final content = rawText.replaceFirst('\uFEFF', '').trim();
    if (content.isEmpty) {
      return const ParsedImportResult(
        nodes: [],
        rawFormat: RawProfileFormat.none,
        isFullProfileCapable: false,
      );
    }

    // 1. Try sing-box JSON
    if (content.startsWith('{')) {
      try {
        final sb = SingBoxJsonParser.parse(content, groupId: groupId);
        if (sb != null && (sb.nodes.isNotEmpty || sb.isFullProfile)) {
          return ParsedImportResult(
            nodes: sb.nodes,
            rawFormat: RawProfileFormat.singBoxJson,
            isFullProfileCapable: sb.isFullProfile,
            rawContent: content,
          );
        }
      } catch (_) {
        // Fall through
      }
    }

    // 1b. Native Rust `axiom_core` fast-path for Clash YAML, Share URIs, and Base64 bundles
    final nativeParsed = AxiomCoreFfi.instance.tryParseSubscription(
      content,
      groupId: groupId,
    );
    if (nativeParsed != null) {
      return ParsedImportResult(
        nodes: nativeParsed.nodes,
        rawFormat: nativeParsed.rawFormat,
        isFullProfileCapable: nativeParsed.isFullProfileCapable,
        rawContent: nativeParsed.rawFormat == RawProfileFormat.clashYaml
            ? content
            : null,
      );
    }

    // 2. Try Clash / Mihomo YAML (handles `proxies:`, `proxy-groups:`, `proxy-providers:`, quoted flow keys & legacy `Proxy:`)
    if (RegExp(
      r'(?:^|\n)\s*"?(?:proxies|proxy-groups|proxy-providers|proxy)"?\s*:',
      caseSensitive: false,
    ).hasMatch(content)) {
      try {
        final clash = ClashYamlParser.parse(content, groupId: groupId);
        if (clash != null &&
            (clash.nodes.isNotEmpty || clash.hasGroupsOrRules)) {
          return ParsedImportResult(
            nodes: clash.nodes,
            rawFormat: RawProfileFormat.clashYaml,
            isFullProfileCapable: clash.hasGroupsOrRules,
            rawContent: content,
          );
        }
      } catch (_) {
        // Fall through
      }
    }

    // 3. Try direct URI lines
    final directNodes = _parseUriLines(content, groupId);
    if (directNodes.isNotEmpty) {
      return ParsedImportResult(
        nodes: directNodes,
        rawFormat: RawProfileFormat.none,
        isFullProfileCapable: false,
      );
    }

    // 4. Try Base64-decoded URI lines (standard V2Ray / URI subscription)
    try {
      final decoded = utf8.decode(base64.decode(decodeBase64Flexible(content)));
      final b64Nodes = _parseUriLines(decoded, groupId);
      if (b64Nodes.isNotEmpty) {
        return ParsedImportResult(
          nodes: b64Nodes,
          rawFormat: RawProfileFormat.none,
          isFullProfileCapable: false,
        );
      }
    } catch (_) {
      // Not valid base64
    }

    return const ParsedImportResult(
      nodes: [],
      rawFormat: RawProfileFormat.none,
      isFullProfileCapable: false,
    );
  }

  /// Resolves external Clash `proxy-providers` / `rule-providers` if present, then parses content.
  static Future<ParsedImportResult> resolveAndParseContent(
    String rawText, {
    String groupId = 'default',
    String userAgent = 'clash.meta/v1.18.0',
    int? localProxyPort,
    bool requireProxy = false,
  }) async {
    var effectiveText = rawText.replaceFirst('\uFEFF', '').trim();
    if (ClashProviderResolver.hasExternalProviders(effectiveText)) {
      effectiveText = await ClashProviderResolver.resolveYamlProviders(
        effectiveText,
        userAgent: userAgent,
        localProxyPort: localProxyPort,
        requireProxy: requireProxy,
      );
    }
    return effectiveText.length > 16384
        ? Isolate.run(() => parseContent(effectiveText, groupId: groupId))
        : parseContent(effectiveText, groupId: groupId);
  }

  static List<ProxyNode> _parseUriLines(String text, String groupId) {
    final nodes = <ProxyNode>[];
    for (final rawLine in const LineSplitter().convert(text)) {
      final node = ShareUriParser.parseLine(rawLine, groupId: groupId);
      if (node != null) {
        nodes.add(node);
      }
    }
    return nodes;
  }

  /// Downloads a remote subscription URL and parses both body and `Subscription-Userinfo`.
  /// When [localProxyPort] is supplied (e.g. while proxy tunnel is active), routes the HTTP
  /// request strictly through `127.0.0.1:<localProxyPort>` so the user's real IP never leaks.
  /// When [requireProxy] is true, refuses to open any direct socket if [localProxyPort] is missing.
  static Future<FetchedSubscription> fetchRemote({
    required String url,
    required String groupId,
    String userAgent = 'clash.meta/v1.18.0',
    int? localProxyPort,
    bool requireProxy = false,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (requireProxy && (localProxyPort == null || localProxyPort <= 0)) {
      throw StateError(
        tr('Update only when connected is enabled; direct fetch blocked'),
      );
    }
    final uri = Uri.parse(url.trim());
    final client = HttpClient()..connectionTimeout = timeout;
    if (localProxyPort != null && localProxyPort > 0) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$localProxyPort';
    }
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
      final res = await req.close().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException(
          trArgs(
            'Subscription fetch failed: HTTP {code} ({host})',
            {'code': res.statusCode, 'host': uri.host},
          ),
        );
      }

      const int maxBytes = 25 * 1024 * 1024; // 25 MB safety cap
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(timeout)) {
        if (builder.length + chunk.length > maxBytes) {
          throw FormatException(tr('Subscription exceeds 25 MB safety limit'));
        }
        builder.add(chunk);
      }
      final rawBytes = builder.takeBytes();

      final userInfoHeader = res.headers.value('subscription-userinfo');
      final trafficInfo = SubscriptionTrafficInfo.parseHeader(userInfoHeader);
      final suggestedName = _extractSuggestedName(res.headers);
      var decodedText = utf8.decode(rawBytes, allowMalformed: true);
      if (ClashProviderResolver.hasExternalProviders(decodedText)) {
        decodedText = await ClashProviderResolver.resolveYamlProviders(
          decodedText,
          userAgent: userAgent,
          localProxyPort: localProxyPort,
          requireProxy: requireProxy,
        );
      }
      final parsed = decodedText.length > 16384
          ? await Isolate.run(
              () => parseContent(decodedText, groupId: groupId),
            )
          : parseContent(decodedText, groupId: groupId);

      if (parsed.nodes.isEmpty && !parsed.isFullProfileCapable) {
        throw FormatException(
          tr('No valid nodes or profile found in subscription; try switching User-Agent'),
        );
      }

      return FetchedSubscription(
        parsed: parsed,
        trafficInfo: trafficInfo,
        suggestedName: suggestedName,
      );
    } finally {
      client.close(force: true);
    }
  }

  static String? _extractSuggestedName(HttpHeaders headers) {
    final profileTitle = headers.value('profile-title');
    if (profileTitle != null && profileTitle.trim().isNotEmpty) {
      final t = profileTitle.trim();
      if (t.startsWith('base64:')) {
        try {
          return utf8.decode(
            base64.decode(decodeBase64Flexible(t.substring('base64:'.length))),
          );
        } catch (_) {}
      }
      return t;
    }

    final cd = headers.value('content-disposition');
    if (cd != null) {
      final utf8Match = RegExp(r"filename\*=UTF-8''([^;\s]+)", caseSensitive: false)
          .firstMatch(cd);
      if (utf8Match != null) {
        return Uri.decodeComponent(utf8Match.group(1)!).trim();
      }
      final simpleMatch = RegExp(r'filename="?([^";]+)"?', caseSensitive: false)
          .firstMatch(cd);
      if (simpleMatch != null) {
        return simpleMatch.group(1)!.trim();
      }
    }
    return null;
  }
}
