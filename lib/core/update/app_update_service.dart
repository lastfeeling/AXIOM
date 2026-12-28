import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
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
    this.windowsPortableUrl,
    this.windowsPortableFileName,
    this.windowsPortableSizeBytes = 0,
    this.windowsSetupUrl,
    this.windowsSetupFileName,
    this.windowsSetupSizeBytes = 0,
    this.checksumsUrl,
  });

  final String version;
  final String tagName;
  final String releaseNotes;
  final String releasePageUrl;
  final String? apkDownloadUrl;
  final String? apkFileName;
  final int apkSizeBytes;
  final String? windowsPortableUrl;
  final String? windowsPortableFileName;
  final int windowsPortableSizeBytes;
  final String? windowsSetupUrl;
  final String? windowsSetupFileName;
  final int windowsSetupSizeBytes;
  final String? checksumsUrl;

  ({String? url, String? fileName, int sizeBytes, bool isSetupExe})
      resolvePlatformAsset({required bool isWindows, required bool preferSetup}) {
    if (!isWindows) {
      return (
        url: apkDownloadUrl,
        fileName: apkFileName,
        sizeBytes: apkSizeBytes,
        isSetupExe: false,
      );
    }
    if (preferSetup && windowsSetupUrl != null && windowsSetupUrl!.isNotEmpty) {
      return (
        url: windowsSetupUrl,
        fileName: windowsSetupFileName,
        sizeBytes: windowsSetupSizeBytes,
        isSetupExe: true,
      );
    }
    if (windowsPortableUrl != null && windowsPortableUrl!.isNotEmpty) {
      return (
        url: windowsPortableUrl,
        fileName: windowsPortableFileName,
        sizeBytes: windowsPortableSizeBytes,
        isSetupExe: false,
      );
    }
    return (
      url: windowsSetupUrl,
      fileName: windowsSetupFileName,
      sizeBytes: windowsSetupSizeBytes,
      isSetupExe: true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppUpdateInfo &&
      other.version == version &&
      other.tagName == tagName &&
      other.apkDownloadUrl == apkDownloadUrl &&
      other.windowsPortableUrl == windowsPortableUrl &&
      other.windowsSetupUrl == windowsSetupUrl;

  @override
  int get hashCode => Object.hash(
        version,
        tagName,
        apkDownloadUrl,
        windowsPortableUrl,
        windowsSetupUrl,
      );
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
    String? winPortableUrl;
    String? winPortableName;
    int winPortableSize = 0;
    String? winSetupUrl;
    String? winSetupName;
    int winSetupSize = 0;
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
        if (low.contains('windows') && low.endsWith('.zip')) {
          winPortableUrl = url;
          winPortableName = name;
          winPortableSize = size;
          continue;
        }
        if (low.contains('windows') && low.endsWith('.exe')) {
          winSetupUrl = url;
          winSetupName = name;
          winSetupSize = size;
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
      windowsPortableUrl: winPortableUrl,
      windowsPortableFileName: winPortableName,
      windowsPortableSizeBytes: winPortableSize,
      windowsSetupUrl: winSetupUrl,
      windowsSetupFileName: winSetupName,
      windowsSetupSizeBytes: winSetupSize,
      checksumsUrl: checksumsUrl,
    );
  }

  /// Detects whether the current Windows runtime was installed via Inno Setup (`unins000.exe` present).
  static bool isWindowsSetupInstall([String? executablePath]) {
    if (!Platform.isWindows && executablePath == null) return false;
    final exe = executablePath ?? Platform.resolvedExecutable;
    final dir = File(exe).parent;
    return File('${dir.path}${Platform.pathSeparator}unins000.exe')
        .existsSync();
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

  /// Fetches expected SHA-256 checksum for [assetFileName] (or [info.apkFileName]) from `SHA256SUMS.txt`.
  static Future<String?> fetchExpectedSha256(
    AppUpdateInfo info, {
    String? assetFileName,
    int? localProxyPort,
  }) async {
    final sumsUrl = info.checksumsUrl;
    final fileName = assetFileName ?? info.apkFileName;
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

  /// Downloads any release package (`.apk`, `.zip`, or `.exe`) into `<cacheDir>/axiom_updates/` with live byte progress.
  static Future<File> downloadReleaseAsset({
    required String downloadUrl,
    required String fileName,
    required int expectedSizeBytes,
    int? localProxyPort,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    if (downloadUrl.isEmpty) {
      throw StateError('Release asset download URL is empty');
    }
    final cacheDir = await getTemporaryDirectory();
    final updatesDir =
        Directory('${cacheDir.path}${Platform.pathSeparator}axiom_updates');
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }
    final safeName =
        fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final targetFile =
        File('${updatesDir.path}${Platform.pathSeparator}$safeName');

    if (await targetFile.exists()) {
      final existingLen = await targetFile.length();
      if (expectedSizeBytes > 0 && existingLen == expectedSizeBytes) {
        onProgress?.call(existingLen, expectedSizeBytes);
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
            .getUrl(Uri.parse(downloadUrl))
            .timeout(const Duration(seconds: 25));
        req.headers.set(HttpHeaders.userAgentHeader, 'AXIOM/$kAxiomVersion');
        final res = await req.close().timeout(const Duration(seconds: 25));
        if (res.statusCode < 200 || res.statusCode >= 300) {
          await res.drain<void>();
          throw HttpException('HTTP ${res.statusCode}');
        }
        final total =
            res.contentLength > 0 ? res.contentLength : expectedSizeBytes;
        sink = partFile.openWrite();
        var received = 0;
        var lastReportMs = 0;
        await for (final chunk
            in res.timeout(const Duration(seconds: 60))) {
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

        if (received < 512 * 1024) {
          throw const FormatException('Downloaded package is unexpectedly small');
        }
        if (expectedSizeBytes > 0 && received != expectedSizeBytes) {
          throw const FormatException('Downloaded package size mismatch');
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

  /// Downloads the release APK into `<cacheDir>/axiom_updates/<fileName>` with live byte progress.
  static Future<File> downloadApk({
    required AppUpdateInfo info,
    int? localProxyPort,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) {
    final url = info.apkDownloadUrl;
    if (url == null || url.isEmpty) {
      throw StateError('No APK asset found in release ${info.tagName}');
    }
    return downloadReleaseAsset(
      downloadUrl: url,
      fileName: info.apkFileName ?? 'AXIOM-${info.tagName}.apk',
      expectedSizeBytes: info.apkSizeBytes,
      localProxyPort: localProxyPort,
      onProgress: onProgress,
    );
  }

  /// Computes the lowercase 64-char hex SHA-256 digest of [file] in pure Dart
  /// without spawning external shell commands.
  static Future<String?> computeWindowsFileSha256(File file) async {
    try {
      if (!await file.exists()) return null;
      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString().toLowerCase();
    } catch (_) {
      return null;
    }
  }

  /// Extracts a `.zip` archive into [destinationDir] on Windows using built-in
  /// `tar.exe` (`bsdtar` on Windows 10 1803+ / Windows 11), falling back to `Expand-Archive`.
  static Future<void> extractWindowsZipArchive({
    required File zipFile,
    required Directory destinationDir,
  }) async {
    try {
      final tarRes = await Process.run('tar.exe', [
        '-xf',
        zipFile.path,
        '-C',
        destinationDir.path,
      ]);
      if (tarRes.exitCode == 0) return;
    } catch (_) {}

    final extractRes = await Process.run(
      'powershell.exe',
      const [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'Microsoft.PowerShell.Archive\Expand-Archive -LiteralPath $env:AXIOM_ZIP_SRC -DestinationPath $env:AXIOM_ZIP_DST -Force',
      ],
      environment: {
        'AXIOM_ZIP_SRC': zipFile.path,
        'AXIOM_ZIP_DST': destinationDir.path,
      },
    );
    if (extractRes.exitCode != 0) {
      throw FormatException(
        'Failed to extract portable archive: ${extractRes.stderr}',
      );
    }
  }

  /// Detects whether AXIOM was registered as a per-user (`HKCU`) Inno Setup install.
  static Future<bool> _isCurrentUserInnoInstall() async {
    if (!Platform.isWindows) return true;
    try {
      final res = await Process.run('reg.exe', const [
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\{9A3E5F12-7B44-4E8D-9C21-4F8A21D9E601}_is1',
      ]);
      if (res.exitCode == 0) return true;
      final lmRes = await Process.run('reg.exe', const [
        'query',
        r'HKLM\Software\Microsoft\Windows\CurrentVersion\Uninstall\{9A3E5F12-7B44-4E8D-9C21-4F8A21D9E601}_is1',
      ]);
      if (lmRes.exitCode == 0) return false;
    } catch (_) {}
    final exeLower = Platform.resolvedExecutable.toLowerCase();
    return !exeLower.contains(r'\program files');
  }

  static String _escapeBatchValue(String value) => value.replaceAll('%', '%%');

  /// Verifies SHA-256 in pure Dart, stages extraction if `.zip`, and spawns a
  /// detached `cmd.exe /d /c` updater script (note: `powershell.exe` exits
  /// immediately under Win32 `DETACHED_PROCESS` with null stdin, whereas
  /// `cmd.exe` executes reliably without flashing a console window).
  static Future<void> stageAndSpawnWindowsUpdater({
    required File packageFile,
    required bool isSetupExe,
    required String version,
    String? expectedSha256,
  }) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('Windows updater is only supported on Windows');
    }

    // 1. Verify SHA-256 integrity if checksum was published
    if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
      final actual = await computeWindowsFileSha256(packageFile);
      if (actual == null || actual != expectedSha256.trim().toLowerCase()) {
        try {
          await packageFile.delete();
        } catch (_) {}
        throw const FormatException('SHA-256 checksum verification failed');
      }
    }

    final currentExe = Platform.resolvedExecutable;
    final appDir = File(currentExe).parent.path;
    final currentPid = pid;
    final tempDir = await getTemporaryDirectory();
    final safeVer = version.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final scriptFile = File(
      '${tempDir.path}${Platform.pathSeparator}_axiom_updater_$safeVer.cmd',
    );

    final escPkg = _escapeBatchValue(packageFile.path);
    final escDst = _escapeBatchValue(appDir);
    final escExe = _escapeBatchValue(currentExe);

    if (isSetupExe) {
      final perUser = await _isCurrentUserInnoInstall();
      final scopeFlag = perUser ? '/CURRENTUSER' : '/ALLUSERS';
      final bat = '''@echo off\r
chcp 65001 >nul\r
setlocal\r
for /L %%i in (1,1,45) do (\r
  tasklist /FI "PID eq $currentPid" /NH 2>nul | find "$currentPid" >nul\r
  if errorlevel 1 goto :wait_done\r
  ping -n 2 127.0.0.1 >nul\r
)\r
:wait_done\r
set "SVC_WAS_RUNNING=0"\r
sc query AXIOMTunService 2>nul | find "RUNNING" >nul\r
if not errorlevel 1 (\r
  set "SVC_WAS_RUNNING=1"\r
  net stop AXIOMTunService >nul 2>&1\r
  ping -n 2 127.0.0.1 >nul\r
)\r
"$escPkg" /SILENT /NORESTART /CLOSEAPPLICATIONS $scopeFlag "/DIR=$escDst"\r
if "%SVC_WAS_RUNNING%"=="1" net start AXIOMTunService >nul 2>&1\r
start "" "$escExe"\r
del /f /q "$escPkg" >nul 2>&1\r
del /f /q "%~f0" >nul 2>&1\r
''';
      await scriptFile.writeAsString(bat, flush: true);
    } else {
      // Pre-extract portable zip before closing AXIOM so corrupt archives fail safely
      final stageDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}axiom_stage_$safeVer',
      );
      if (await stageDir.exists()) {
        await stageDir.delete(recursive: true);
      }
      await stageDir.create(recursive: true);

      await extractWindowsZipArchive(
        zipFile: packageFile,
        destinationDir: stageDir,
      );

      // Locate extracted root containing AXIOM.exe (handles flat zip or single top-level folder)
      String sourceRoot = stageDir.path;
      if (!await File('$sourceRoot${Platform.pathSeparator}AXIOM.exe')
          .exists()) {
        final subDirs = await stageDir
            .list()
            .where((e) => e is Directory)
            .cast<Directory>()
            .toList();
        for (final sub in subDirs) {
          if (await File('${sub.path}${Platform.pathSeparator}AXIOM.exe')
              .exists()) {
            sourceRoot = sub.path;
            break;
          }
        }
      }
      if (!await File('$sourceRoot${Platform.pathSeparator}AXIOM.exe')
          .exists()) {
        throw const FormatException(
          'Extracted portable package does not contain AXIOM.exe',
        );
      }

      final escSrc = _escapeBatchValue(sourceRoot);
      final escStage = _escapeBatchValue(stageDir.path);

      final bat = '''@echo off\r
chcp 65001 >nul\r
setlocal\r
for /L %%i in (1,1,45) do (\r
  tasklist /FI "PID eq $currentPid" /NH 2>nul | find "$currentPid" >nul\r
  if errorlevel 1 goto :wait_done\r
  ping -n 2 127.0.0.1 >nul\r
)\r
:wait_done\r
set "SVC_WAS_RUNNING=0"\r
sc query AXIOMTunService 2>nul | find "RUNNING" >nul\r
if not errorlevel 1 (\r
  set "SVC_WAS_RUNNING=1"\r
  net stop AXIOMTunService >nul 2>&1\r
  ping -n 2 127.0.0.1 >nul\r
)\r
ping -n 2 127.0.0.1 >nul\r
robocopy "$escSrc" "$escDst" /E /R:5 /W:1 /NFL /NDL /NJH /NJS /NP >nul 2>&1\r
if "%SVC_WAS_RUNNING%"=="1" net start AXIOMTunService >nul 2>&1\r
start "" "$escExe"\r
del /f /q "$escPkg" >nul 2>&1\r
rmdir /s /q "$escStage" >nul 2>&1\r
del /f /q "%~f0" >nul 2>&1\r
''';
      await scriptFile.writeAsString(bat, flush: true);
    }

    await spawnDetachedWindowsBatch(scriptFile);
  }

  /// Launches a `.cmd` script via `cmd.exe /d /c` in [ProcessStartMode.detached].
  static Future<Process> spawnDetachedWindowsBatch(File batchFile) {
    return Process.start(
      'cmd.exe',
      ['/d', '/c', batchFile.path],
      mode: ProcessStartMode.detached,
    );
  }
}
