import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../constants/app_version.dart';

/// Metadata for a newer GitHub Release available for AXIOM.
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.tagName,
    required this.releaseNotes,
    required this.releasePageUrl,
    this.apkDownloadUrl,
    this.apkFileName,
    this.apkSizeBytes = 0,
    this.checksumsUrl,
  });

  final String version;
  final String tagName;
  final String releaseNotes;
  final String releasePageUrl;
  final String? apkDownloadUrl;
  final String? apkFileName;
  final int apkSizeBytes;
  final String? checksumsUrl;

  @override
  bool operator ==(Object other) =>
      other is AppUpdateInfo &&
      other.version == version &&
      other.tagName == tagName &&
      other.apkDownloadUrl == apkDownloadUrl;

  @override
  int get hashCode => Object.hash(version, tagName, apkDownloadUrl);
}

/// Checks GitHub Releases for newer AXIOM versions and downloads verified Android APKs.
class AppUpdateService {
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/lastfeeling/AXIOM/releases/latest';
  static const String releasesPageUrl =
      'https://github.com/lastfeeling/AXIOM/releases/latest';

  /// Strips leading `v`/`V` and trailing `+build` or `-pre` suffixes.
  static String normalizeVersion(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx >= 0) s = s.substring(0, plusIdx);
    final dashIdx = s.indexOf('-');
    if (dashIdx >= 0) s = s.substring(0, dashIdx);
    return s.trim();
  }

  /// Compares two dot-separated semantic versions (`a > b` -> `> 0`, equal -> `0`, `a < b` -> `< 0`).
  static int compareSemver(String a, String b) {
    final pa = normalizeVersion(a)
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList(growable: false);
    final pb = normalizeVersion(b)
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList(growable: false);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static bool isNewerVersion(
    String remoteVersion, {
    String currentVersion = kAxiomVersion,
  }) {
    final normRemote = normalizeVersion(remoteVersion);
    if (normRemote.isEmpty) return false;
    return compareSemver(normRemote, currentVersion) > 0;
  }

  /// Parses GitHub `/releases/latest` JSON and picks the matching Android APK asset.
  static AppUpdateInfo? parseLatestReleaseJson(
    String rawJson, {
    String deviceAbi = 'arm64-v8a',
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return null;
    if (decoded['draft'] == true || decoded['prerelease'] == true) {
      return null;
    }
    final tagName = decoded['tag_name']?.toString().trim() ?? '';
    final version = normalizeVersion(tagName);
    if (version.isEmpty) return null;

    final htmlUrl =
        decoded['html_url']?.toString().trim() ?? releasesPageUrl;
    final body = decoded['body']?.toString().trim() ?? '';

    String? arm64Url;
    String? arm64Name;
    int arm64Size = 0;
    String? universalUrl;
    String? universalName;
    int universalSize = 0;
    String? fallbackApkUrl;
    String? fallbackApkName;
    int fallbackApkSize = 0;
    String? checksumsUrl;

    final rawAssets = decoded['assets'];
    if (rawAssets is List) {
      for (final item in rawAssets) {
        if (item is! Map) continue;
        final name = item['name']?.toString().trim() ?? '';
        final url = item['browser_download_url']?.toString().trim() ?? '';
        final size = (item['size'] as num?)?.toInt() ?? 0;
        if (name.isEmpty || url.isEmpty) continue;
        final low = name.toLowerCase();
        if (low == 'sha256sums.txt') {
          checksumsUrl = url;
          continue;
        }
        if (!low.endsWith('.apk')) continue;
        if (low.contains('arm64')) {
          arm64Url = url;
          arm64Name = name;
          arm64Size = size;
        } else if (low.contains('universal')) {
          universalUrl = url;
          universalName = name;
          universalSize = size;
        } else {
          fallbackApkUrl ??= url;
          fallbackApkName ??= name;
          fallbackApkSize = fallbackApkSize == 0 ? size : fallbackApkSize;
        }
      }
    }

    final preferArm64 = deviceAbi.toLowerCase().contains('arm64');
    final String? chosenUrl;
    final String? chosenName;
    final int chosenSize;
    if (preferArm64 && arm64Url != null) {
      chosenUrl = arm64Url;
      chosenName = arm64Name;
      chosenSize = arm64Size;
    } else if (universalUrl != null) {
      chosenUrl = universalUrl;
      chosenName = universalName;
      chosenSize = universalSize;
    } else if (arm64Url != null) {
      chosenUrl = arm64Url;
      chosenName = arm64Name;
      chosenSize = arm64Size;
    } else {
      chosenUrl = fallbackApkUrl;
      chosenName = fallbackApkName;
      chosenSize = fallbackApkSize;
    }

    return AppUpdateInfo(
      version: version,
      tagName: tagName,
      releaseNotes: body,
      releasePageUrl: htmlUrl.isNotEmpty ? htmlUrl : releasesPageUrl,
      apkDownloadUrl: chosenUrl,
      apkFileName: chosenName,
      apkSizeBytes: chosenSize,
      checksumsUrl: checksumsUrl,
    );
  }

  /// Extracts the expected 64-char hex SHA-256 hash for [fileName] from `SHA256SUMS.txt`.
  static String? parseSha256ForAsset(String sumsText, String fileName) {
    final target = fileName.trim().toLowerCase();
    if (target.isEmpty) return null;
    for (final rawLine in const LineSplitter().convert(sumsText)) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final hash = parts.first.trim().toLowerCase();
      final name = parts.last.trim().replaceFirst('*', '').toLowerCase();
      if (name == target && RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
        return hash;
      }
    }
    return null;
  }

  static Future<String> _fetchText(
    String url, {
    int? localProxyPort,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    Future<String> attempt(int? proxyPort) async {
      final client = HttpClient()..connectionTimeout = timeout;
      if (proxyPort != null && proxyPort > 0) {
        client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
      }
      try {
        final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
        req.headers.set(HttpHeaders.userAgentHeader, 'AXIOM/$kAxiomVersion');
        req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
        final res = await req.close().timeout(timeout);
        if (res.statusCode < 200 || res.statusCode >= 300) {
          await res.drain<void>();
          throw HttpException('HTTP ${res.statusCode}');
        }
        return await utf8.decodeStream(res).timeout(timeout);
      } finally {
        client.close(force: true);
      }
    }

    if (localProxyPort != null && localProxyPort > 0) {
      try {
        return await attempt(localProxyPort);
      } catch (_) {
        // Fallback to direct in case local proxy is cycling
        return attempt(null);
      }
    }
    return attempt(null);
  }

  /// Queries GitHub Releases and returns [AppUpdateInfo] when a strictly newer release exists,
  /// or `null` when already up to date.
  static Future<AppUpdateInfo?> checkForUpdate({
    int? localProxyPort,
    String deviceAbi = 'arm64-v8a',
    String currentVersion = kAxiomVersion,
  }) async {
    final body = await _fetchText(
      latestReleaseApiUrl,
      localProxyPort: localProxyPort,
    );
    final info = parseLatestReleaseJson(body, deviceAbi: deviceAbi);
    if (info == null) return null;
    if (!isNewerVersion(info.version, currentVersion: currentVersion)) {
      return null;
    }
    return info;
  }

  /// Fetches expected SHA-256 checksum for [info.apkFileName] from `SHA256SUMS.txt`, if available.
  static Future<String?> fetchExpectedSha256(
    AppUpdateInfo info, {
    int? localProxyPort,
  }) async {
    final sumsUrl = info.checksumsUrl;
    final fileName = info.apkFileName;
    if (sumsUrl == null ||
        sumsUrl.isEmpty ||
        fileName == null ||
        fileName.isEmpty) {
      return null;
    }
    try {
      final text = await _fetchText(
        sumsUrl,
        localProxyPort: localProxyPort,
        timeout: const Duration(seconds: 10),
      );
      return parseSha256ForAsset(text, fileName);
    } catch (_) {
      return null;
    }
  }

  /// Downloads the release APK into `<cacheDir>/axiom_updates/<fileName>` with live byte progress.
  /// Reuses an existing cached file of matching size if already downloaded.
  static Future<File> downloadApk({
    required AppUpdateInfo info,
    int? localProxyPort,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final url = info.apkDownloadUrl;
    if (url == null || url.isEmpty) {
      throw StateError('No APK asset found in release ${info.tagName}');
    }
    final cacheDir = await getTemporaryDirectory();
    final updatesDir =
        Directory('${cacheDir.path}${Platform.pathSeparator}axiom_updates');
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }
    final safeName = (info.apkFileName ?? 'AXIOM-${info.tagName}.apk')
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final targetFile =
        File('${updatesDir.path}${Platform.pathSeparator}$safeName');

    // Reuse intact cached APK if size matches expected GitHub asset size
    if (await targetFile.exists()) {
      final existingLen = await targetFile.length();
      if (info.apkSizeBytes > 0 && existingLen == info.apkSizeBytes) {
        onProgress?.call(existingLen, info.apkSizeBytes);
        return targetFile;
      }
    }

    final partFile = File('${targetFile.path}.part');
    if (await partFile.exists()) {
      try {
        await partFile.delete();
      } catch (_) {}
    }

    Future<File> runDownload(int? proxyPort) async {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 20);
      if (proxyPort != null && proxyPort > 0) {
        client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
      }
      IOSink? sink;
      try {
        final req = await client
            .getUrl(Uri.parse(url))
            .timeout(const Duration(seconds: 25));
        req.headers.set(HttpHeaders.userAgentHeader, 'AXIOM/$kAxiomVersion');
        final res = await req.close().timeout(const Duration(seconds: 25));
        if (res.statusCode < 200 || res.statusCode >= 300) {
          await res.drain<void>();
          throw HttpException('HTTP ${res.statusCode}');
        }
        final total =
            res.contentLength > 0 ? res.contentLength : info.apkSizeBytes;
        sink = partFile.openWrite();
        var received = 0;
        var lastReportMs = 0;
        await for (final chunk
            in res.timeout(const Duration(seconds: 45))) {
          sink.add(chunk);
          received += chunk.length;
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (nowMs - lastReportMs >= 80 || (total > 0 && received >= total)) {
            lastReportMs = nowMs;
            onProgress?.call(received, total);
          }
        }
        await sink.flush();
        await sink.close();
        sink = null;

        if (received < 1024 * 1024) {
          throw const FormatException('Downloaded APK is unexpectedly small');
        }
        if (info.apkSizeBytes > 0 && received != info.apkSizeBytes) {
          throw const FormatException('Downloaded APK size mismatch');
        }
        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        await partFile.rename(targetFile.path);
        return targetFile;
      } catch (_) {
        try {
          await sink?.close();
        } catch (_) {}
        if (await partFile.exists()) {
          try {
            await partFile.delete();
          } catch (_) {}
        }
        rethrow;
      } finally {
        client.close(force: true);
      }
    }

    if (localProxyPort != null && localProxyPort > 0) {
      try {
        return await runDownload(localProxyPort);
      } catch (_) {
        return runDownload(null);
      }
    }
    return runDownload(null);
  }
}
