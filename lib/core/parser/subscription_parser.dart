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
    this.effectiveUserAgent,
  });

  final ParsedImportResult parsed;
  final SubscriptionTrafficInfo? trafficInfo;
  final String? suggestedName;
  final String? effectiveUserAgent;
}

class _FetchOnceResult {
  const _FetchOnceResult({
    required this.statusCode,
    required this.userAgent,
    this.bodyBytes,
    this.errorMessage,
    this.userInfoHeader,
    this.suggestedName,
  });

  final int statusCode;
  final String userAgent;
  final Uint8List? bodyBytes;
  final String? errorMessage;
  final String? userInfoHeader;
  final String? suggestedName;

  bool get isSuccess => statusCode >= 200 && statusCode < 300;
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
    String userAgent = kDefaultSubscriptionUserAgent,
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
    String userAgent = kDefaultSubscriptionUserAgent,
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
    final primaryUa = userAgent.trim().isEmpty
        ? kDefaultSubscriptionUserAgent
        : userAgent.trim();
    const fallbackUserAgents = <String>[
      'mihomo/1.19.36',
      kDefaultSubscriptionUserAgent,
    ];

    final client = HttpClient()..connectionTimeout = timeout;
    if (localProxyPort != null && localProxyPort > 0) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$localProxyPort';
    }
    try {
      final triedUas = <String>{primaryUa};
      var attempt = await _fetchOnce(
        client: client,
        uri: uri,
        userAgent: primaryUa,
        timeout: timeout,
      );
      if (attempt.statusCode == 422 || attempt.statusCode == 403) {
        for (final fallbackUa in fallbackUserAgents) {
          if (!triedUas.add(fallbackUa)) continue;
          attempt = await _fetchOnce(
            client: client,
            uri: uri,
            userAgent: fallbackUa,
            timeout: timeout,
          );
          if (attempt.isSuccess ||
              (attempt.statusCode != 422 && attempt.statusCode != 403)) {
            break;
          }
        }
      }

      if (!attempt.isSuccess) {
        final baseErr = trArgs(
          'Subscription fetch failed: HTTP {code} ({host})',
          {'code': attempt.statusCode, 'host': uri.host},
        );
        final serverMsg = attempt.errorMessage;
        throw HttpException(
          serverMsg != null && serverMsg.isNotEmpty
              ? '$baseErr — $serverMsg'
              : baseErr,
        );
      }

      final rawBytes = attempt.bodyBytes ?? Uint8List(0);
      final trafficInfo =
          SubscriptionTrafficInfo.parseHeader(attempt.userInfoHeader);
      final suggestedName = attempt.suggestedName;
      final effectiveUa = attempt.userAgent;

      var decodedText = utf8.decode(rawBytes, allowMalformed: true);
      if (ClashProviderResolver.hasExternalProviders(decodedText)) {
        decodedText = await ClashProviderResolver.resolveYamlProviders(
          decodedText,
          userAgent: effectiveUa,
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
        effectiveUserAgent: effectiveUa,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<_FetchOnceResult> _fetchOnce({
    required HttpClient client,
    required Uri uri,
    required String userAgent,
    required Duration timeout,
  }) async {
    final req = await client.getUrl(uri).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, userAgent);
    req.headers.set(HttpHeaders.acceptHeader, '*/*');
    final res = await req.close().timeout(timeout);

    if (res.statusCode < 200 || res.statusCode >= 300) {
      const int maxErrorBytes = 16 * 1024;
      final errBuilder = BytesBuilder(copy: false);
      try {
        await for (final chunk in res.timeout(timeout)) {
          final remaining = maxErrorBytes - errBuilder.length;
          if (remaining <= 0) break;
          if (chunk.length <= remaining) {
            errBuilder.add(chunk);
          } else {
            errBuilder.add(chunk.sublist(0, remaining));
            break;
          }
        }
      } catch (_) {
        // Ignore stream errors while sampling error payload
      }
      return _FetchOnceResult(
        statusCode: res.statusCode,
        userAgent: userAgent,
        errorMessage: _extractServerErrorMessage(errBuilder.takeBytes()),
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

    return _FetchOnceResult(
      statusCode: res.statusCode,
      userAgent: userAgent,
      bodyBytes: builder.takeBytes(),
      userInfoHeader: res.headers.value('subscription-userinfo'),
      suggestedName: _extractSuggestedName(res.headers),
    );
  }

  static String? _extractServerErrorMessage(Uint8List rawBytes) {
    if (rawBytes.isEmpty) return null;
    final text = utf8.decode(rawBytes, allowMalformed: true).trim();
    if (!text.startsWith('{')) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        final msg = decoded['message'];
        if (msg is String) {
          final cleaned = msg.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
          if (cleaned.isNotEmpty) return cleaned;
        }
      }
    } catch (_) {
      // Not valid JSON or truncated beyond 16 KB
    }
    return null;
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
