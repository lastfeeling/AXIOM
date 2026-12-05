import '../l10n/app_i18n.dart';

/// Parses one-click subscription import deep links (`clash://`, `clashmeta://`,
/// `sing-box://`, `axiom://`) and strips sensitive URL query/path tokens from error logs.
class ParsedSubscriptionDeepLink {
  const ParsedSubscriptionDeepLink({
    required this.subscriptionUrl,
    this.name,
  });

  final String subscriptionUrl;
  final String? name;
}

class SubscriptionDeepLinkParser {
  static const Set<String> supportedSchemes = <String>{
    'clash',
    'clashmeta',
    'sing-box',
    'axiom',
  };

  /// Parses `clash://install-config?url=...&name=...`,
  /// `sing-box://import-remote-profile?url=...#name`, and `axiom://import?url=...`.
  static ParsedSubscriptionDeepLink? parse(String? raw) {
    if (raw == null) return null;
    var trimmed = raw.trim();
    if (trimmed.length >= 2 &&
        trimmed.startsWith('"') &&
        trimmed.endsWith('"')) {
      trimmed = trimmed.substring(1, trimmed.length - 1).trim();
    }
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (!supportedSchemes.contains(scheme)) return null;

    String? rawTarget = uri.queryParameters['url'] ??
        uri.queryParameters['config'] ??
        uri.queryParameters['sub'];
    if (rawTarget == null || rawTarget.trim().isEmpty) return null;

    var candidate = rawTarget.trim();
    // Unwrap double-encoded subscription URLs (`https%253A%252F%252F...`)
    for (int i = 0; i < 2; i++) {
      final lower = candidate.toLowerCase();
      if (lower.startsWith('http%3a') || lower.startsWith('https%3a')) {
        try {
          candidate = Uri.decodeComponent(candidate).trim();
        } catch (_) {
          break;
        }
      } else {
        break;
      }
    }

    final targetUri = Uri.tryParse(candidate);
    if (targetUri == null ||
        (targetUri.scheme != 'http' && targetUri.scheme != 'https') ||
        targetUri.host.isEmpty) {
      return null;
    }

    String? name = uri.queryParameters['name'] ??
        uri.queryParameters['title'] ??
        uri.queryParameters['remarks'];
    if ((name == null || name.trim().isEmpty) && uri.fragment.isNotEmpty) {
      try {
        name = Uri.decodeComponent(uri.fragment);
      } catch (_) {
        name = uri.fragment;
      }
    }
    final cleanName = name?.trim();

    return ParsedSubscriptionDeepLink(
      subscriptionUrl: candidate,
      name: (cleanName != null && cleanName.isNotEmpty) ? cleanName : null,
    );
  }

  /// Redacts full HTTP/HTTPS URLs inside error/log messages so subscription tokens
  /// in paths or query strings never leak into logs or persisted `lastError` fields.
  static String sanitizeErrorText(Object error) {
    final raw = error.toString();
    return raw.replaceAllMapped(
      RegExp(r'https?://[^\s)>\]]+', caseSensitive: false),
      (m) {
        final matched = m.group(0)!;
        final u = Uri.tryParse(matched);
        if (u == null || u.host.isEmpty) return tr('[Redacted URL]');
        return '${u.scheme}://${u.host}/***';
      },
    );
  }
}
