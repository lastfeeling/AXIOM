import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../l10n/app_i18n.dart';

class WebDavConfig {
  const WebDavConfig({
    required this.url,
    required this.username,
    required this.password,
    this.remotePath = 'AXIOM/axiom_sync.json',
  });

  final String url;
  final String username;
  final String password;
  final String remotePath;

  bool get isConfigured => url.trim().isNotEmpty;
}

/// Pure Dart WebDAV client (`PROPFIND`, `MKCOL`, `PUT`, `GET`) with Basic Auth
/// and proxy-first + direct-fallback transport for LAN NAS and cloud WebDAV servers.
class WebDavSyncService {
  /// Resolves the base directory URI and target backup file URI from [config].
  static ({Uri baseDirUri, Uri fileUri, List<Uri> mkcolDirs}) resolveUris(
    WebDavConfig config,
  ) {
    final rawBase = config.url.trim();
    final parsedBase = Uri.tryParse(rawBase);
    if (parsedBase == null ||
        (!parsedBase.isScheme('http') && !parsedBase.isScheme('https')) ||
        parsedBase.host.isEmpty) {
      throw FormatException(tr('Invalid WebDAV URL'));
    }

    // If the user entered a direct `.json` file URL, use it as-is.
    if (parsedBase.path.toLowerCase().endsWith('.json')) {
      final segs = List<String>.from(parsedBase.pathSegments);
      if (segs.isNotEmpty) segs.removeLast();
      final dirUri = parsedBase.replace(
        pathSegments: [...segs, ''],
      );
      return (baseDirUri: dirUri, fileUri: parsedBase, mkcolDirs: const []);
    }

    final baseSegs = parsedBase.pathSegments
        .where((s) => s.isNotEmpty)
        .toList();
    final relPath = config.remotePath.trim().isEmpty
        ? 'AXIOM/axiom_sync.json'
        : config.remotePath.trim();
    final relSegs = relPath
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    if (relSegs.isEmpty) {
      relSegs.addAll(const ['AXIOM', 'axiom_sync.json']);
    }

    final baseDirUri = parsedBase.replace(
      pathSegments: [...baseSegs, ''],
    );
    final fileUri = parsedBase.replace(
      pathSegments: [...baseSegs, ...relSegs],
    );

    final mkcolDirs = <Uri>[];
    for (int i = 0; i < relSegs.length - 1; i++) {
      mkcolDirs.add(
        parsedBase.replace(
          pathSegments: [...baseSegs, ...relSegs.sublist(0, i + 1), ''],
        ),
      );
    }

    return (baseDirUri: baseDirUri, fileUri: fileUri, mkcolDirs: mkcolDirs);
  }

  static Future<void> testConnection({
    required WebDavConfig config,
    int? localProxyPort,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final uris = resolveUris(config);
    final res = await _requestWithFallback(
      method: 'PROPFIND',
      uri: uris.baseDirUri,
      config: config,
      headers: const {'Depth': '0'},
      localProxyPort: localProxyPort,
      timeout: timeout,
    );
    if (res.statusCode == 200 ||
        res.statusCode == 204 ||
        res.statusCode == 207) {
      return;
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw HttpException(tr('WebDAV authentication failed (HTTP 401/403)'));
    }
    throw HttpException(
      trArgs('WebDAV check failed: HTTP {code}', {'code': res.statusCode}),
    );
  }

  static Future<void> uploadBackupJson({
    required WebDavConfig config,
    required String jsonContent,
    int? localProxyPort,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final uris = resolveUris(config);

    // Ensure intermediate collection folders exist via MKCOL
    for (final dirUri in uris.mkcolDirs) {
      final mkRes = await _requestWithFallback(
        method: 'MKCOL',
        uri: dirUri,
        config: config,
        localProxyPort: localProxyPort,
        timeout: timeout,
      );
      if (mkRes.statusCode == 401 || mkRes.statusCode == 403) {
        throw HttpException(tr('WebDAV authentication failed (HTTP 401/403)'));
      }
      // 201 Created, 405 Already Exists, 200/204/301/409 are acceptable or surfaced by PUT
    }

    final payload = Uint8List.fromList(utf8.encode(jsonContent));
    final putRes = await _requestWithFallback(
      method: 'PUT',
      uri: uris.fileUri,
      config: config,
      bodyBytes: payload,
      headers: const {'Content-Type': 'application/json; charset=utf-8'},
      localProxyPort: localProxyPort,
      timeout: timeout,
    );

    if (putRes.statusCode >= 200 && putRes.statusCode < 300) {
      return;
    }
    if (putRes.statusCode == 401 || putRes.statusCode == 403) {
      throw HttpException(tr('WebDAV authentication failed (HTTP 401/403)'));
    }
    throw HttpException(
      trArgs('WebDAV upload failed: HTTP {code}', {'code': putRes.statusCode}),
    );
  }

  static Future<String> downloadBackupJson({
    required WebDavConfig config,
    int? localProxyPort,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final uris = resolveUris(config);
    final getRes = await _requestWithFallback(
      method: 'GET',
      uri: uris.fileUri,
      config: config,
      localProxyPort: localProxyPort,
      timeout: timeout,
      maxReadBytes: 50 * 1024 * 1024,
    );

    if (getRes.statusCode == 404) {
      throw HttpException(tr('No cloud backup found on WebDAV server'));
    }
    if (getRes.statusCode == 401 || getRes.statusCode == 403) {
      throw HttpException(tr('WebDAV authentication failed (HTTP 401/403)'));
    }
    if (getRes.statusCode < 200 || getRes.statusCode >= 300) {
      throw HttpException(
        trArgs(
          'WebDAV download failed: HTTP {code}',
          {'code': getRes.statusCode},
        ),
      );
    }

    final text = utf8.decode(getRes.bodyBytes, allowMalformed: true).trim();
    if (text.isEmpty) {
      throw FormatException(tr('Cloud backup file is empty'));
    }
    return text;
  }

  static bool _isPrivateHost(String host) {
    final low = host.toLowerCase();
    if (low == 'localhost' || low.endsWith('.local') || low.endsWith('.lan')) {
      return true;
    }
    final ip = InternetAddress.tryParse(host);
    if (ip == null) return false;
    if (ip.isLoopback || ip.isLinkLocal) return true;
    final b = ip.rawAddress;
    if (b.length == 4) {
      if (b[0] == 10 || b[0] == 127) return true;
      if (b[0] == 192 && b[1] == 168) return true;
      if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
    }
    return false;
  }

  static Future<({int statusCode, Uint8List bodyBytes})> _requestWithFallback({
    required String method,
    required Uri uri,
    required WebDavConfig config,
    Map<String, String> headers = const {},
    Uint8List? bodyBytes,
    int? localProxyPort,
    required Duration timeout,
    int maxReadBytes = 2 * 1024 * 1024,
  }) async {
    final useProxyFirst = localProxyPort != null &&
        localProxyPort > 0 &&
        !_isPrivateHost(uri.host);

    if (useProxyFirst) {
      try {
        return await _executeSingle(
          method: method,
          uri: uri,
          config: config,
          headers: headers,
          bodyBytes: bodyBytes,
          proxyPort: localProxyPort,
          timeout: timeout,
          maxReadBytes: maxReadBytes,
        );
      } catch (_) {
        // Fallback to direct connection if local proxy tunnel refused or reset
      }
    }

    return _executeSingle(
      method: method,
      uri: uri,
      config: config,
      headers: headers,
      bodyBytes: bodyBytes,
      proxyPort: null,
      timeout: timeout,
      maxReadBytes: maxReadBytes,
    );
  }

  static Future<({int statusCode, Uint8List bodyBytes})> _executeSingle({
    required String method,
    required Uri uri,
    required WebDavConfig config,
    required Map<String, String> headers,
    required Uint8List? bodyBytes,
    required int? proxyPort,
    required Duration timeout,
    required int maxReadBytes,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    if (proxyPort != null && proxyPort > 0) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
    }
    try {
      final req = await client.openUrl(method, uri).timeout(timeout);
      req.followRedirects = true;
      req.maxRedirects = 4;
      req.headers.set(HttpHeaders.userAgentHeader, 'AXIOM-WebDAV/1.0');
      if (config.username.isNotEmpty || config.password.isNotEmpty) {
        final rawAuth = '${config.username}:${config.password}';
        final encoded = base64.encode(utf8.encode(rawAuth));
        req.headers.set(HttpHeaders.authorizationHeader, 'Basic $encoded');
      }
      for (final e in headers.entries) {
        req.headers.set(e.key, e.value);
      }
      if (bodyBytes != null) {
        req.contentLength = bodyBytes.length;
        req.add(bodyBytes);
      }
      final res = await req.close().timeout(timeout);
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(timeout)) {
        if (builder.length + chunk.length > maxReadBytes) {
          throw FormatException(tr('WebDAV response exceeds size limit'));
        }
        builder.add(chunk);
      }
      return (statusCode: res.statusCode, bodyBytes: builder.takeBytes());
    } finally {
      client.close(force: true);
    }
  }
}
