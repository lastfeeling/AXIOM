import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/core/l10n/app_i18n.dart';
import 'package:mifan/core/update/app_update_service.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/ui/icons/country_flag_icon.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('AppUpdateService', () {
    test('compares semantic versions accurately across tags and build numbers', () {
      expect(AppUpdateService.compareSemver('v1.0.16', '1.0.15'), greaterThan(0));
      expect(AppUpdateService.compareSemver('1.1.0', '1.0.99'), greaterThan(0));
      expect(AppUpdateService.compareSemver('2.0.0', '1.9.9'), greaterThan(0));
      expect(AppUpdateService.compareSemver('v1.0.15+4015', '1.0.15'), 0);
      expect(AppUpdateService.compareSemver('1.0.14', '1.0.15'), lessThan(0));
      expect(
        AppUpdateService.isNewerVersion('v1.0.16', currentVersion: '1.0.15'),
        isTrue,
      );
      expect(
        AppUpdateService.isNewerVersion('v1.0.15', currentVersion: '1.0.15'),
        isFalse,
      );
    });

    test('parses GitHub release JSON, picks ABI-matched APK and SHA-256 checksum', () {
      final sample = jsonEncode({
        'tag_name': 'v1.0.16',
        'draft': false,
        'prerelease': false,
        'html_url': 'https://github.com/lastfeeling/AXIOM/releases/tag/v1.0.16',
        'body': '### Highlights\n- Fixed Windows bugs\n- Added 104 SVG country flags',
        'assets': [
          {
            'name': 'AXIOM-v1.0.16-android-arm64.apk',
            'size': 42000000,
            'browser_download_url': 'https://example.com/arm64.apk',
          },
          {
            'name': 'AXIOM-v1.0.16-android-universal.apk',
            'size': 68000000,
            'browser_download_url': 'https://example.com/universal.apk',
          },
          {
            'name': 'SHA256SUMS.txt',
            'size': 512,
            'browser_download_url': 'https://example.com/SHA256SUMS.txt',
          },
        ],
      });

      final arm64Info = AppUpdateService.parseLatestReleaseJson(
        sample,
        deviceAbi: 'arm64-v8a',
      );
      expect(arm64Info, isNotNull);
      expect(arm64Info!.version, '1.0.16');
      expect(arm64Info.apkDownloadUrl, 'https://example.com/arm64.apk');
      expect(arm64Info.apkFileName, 'AXIOM-v1.0.16-android-arm64.apk');
      expect(arm64Info.apkSizeBytes, 42000000);
      expect(arm64Info.checksumsUrl, 'https://example.com/SHA256SUMS.txt');

      final x86Info = AppUpdateService.parseLatestReleaseJson(
        sample,
        deviceAbi: 'x86_64',
      );
      expect(x86Info!.apkDownloadUrl, 'https://example.com/universal.apk');

      const hash =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      const sums =
          '$hash  AXIOM-v1.0.16-android-arm64.apk\nffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff  other.zip\n';
      expect(
        AppUpdateService.parseSha256ForAsset(
          sums,
          'AXIOM-v1.0.16-android-arm64.apk',
        ),
        hash,
      );
    });

    test('skips draft and prerelease payloads', () {
      final draft = jsonEncode({
        'tag_name': 'v9.9.9',
        'draft': true,
        'prerelease': false,
      });
      expect(AppUpdateService.parseLatestReleaseJson(draft), isNull);
    });

    test('AppSettings persists autoCheckUpdates and ignoredUpdateVersion', () {
      const base = AppSettings();
      expect(base.autoCheckUpdates, isFalse);
      expect(base.ignoredUpdateVersion, isNull);

      final updated = base.copyWith(
        autoCheckUpdates: true,
        ignoredUpdateVersion: '1.0.16',
      );
      final roundTrip = AppSettings.fromJson(updated.toJson());
      expect(roundTrip.autoCheckUpdates, isTrue);
      expect(roundTrip.ignoredUpdateVersion, '1.0.16');

      final cleared = roundTrip.copyWith(clearIgnoredUpdateVersion: true);
      expect(cleared.ignoredUpdateVersion, isNull);
    });

    test('computes SHA-256 file digest cleanly across paths with spaces', () async {
      final tmp = await Directory.systemTemp.createTemp('axiom_hash_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final sub = Directory('${tmp.path}${Platform.pathSeparator}sub dir');
      await sub.create(recursive: true);
      final f = File('${sub.path}${Platform.pathSeparator}sample pkg.bin');
      await f.writeAsBytes(utf8.encode('axiom-sha256-verify'), flush: true);
      final actual = await AppUpdateService.computeWindowsFileSha256(f);
      expect(
        actual,
        '71d9979f43499d5f2e6e5e2d4535b9a85ac0fe9cf43ae870076401d93d5fd171',
      );
    });

    test('spawns detached Windows batch updater reliably without console stdin', () async {
      if (!Platform.isWindows) return;
      final tmp = await Directory.systemTemp.createTemp('axiom_bat_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final marker = File('${tmp.path}${Platform.pathSeparator}ran.txt');
      final bat = File('${tmp.path}${Platform.pathSeparator}upd.cmd');
      await bat.writeAsString(
        '@echo off\r\nchcp 65001 >nul\r\necho OK>"${marker.path}"\r\n',
        flush: true,
      );
      await AppUpdateService.spawnDetachedWindowsBatch(bat);
      var exists = false;
      for (int i = 0; i < 100; i++) {
        if (await marker.exists()) {
          exists = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(exists, isTrue);
    });
  });

  group('CountryFlagIcon full 4:3 SVG coverage', () {
    test('every region code in node_matchers.json has a bundled 4:3 SVG flag asset', () {
      final raw = File('assets/l10n/node_matchers.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final aliases = (decoded['regionAliases'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      for (final entry in aliases) {
        final code = entry['code'].toString().toUpperCase();
        final path = CountryFlagIcon.assetPathForCode(code);
        expect(path, isNotNull, reason: 'Missing CountryFlagIcon support for $code');
        expect(
          File(path!).existsSync(),
          isTrue,
          reason: 'Missing bundled SVG file $path for $code',
        );
      }
      // Verify UK alias resolves cleanly to gb.svg
      expect(CountryFlagIcon.assetPathForCode('UK'), 'assets/icons/flags/gb.svg');
      // Verify previously missing flags are all bundled
      for (final code in const [
        'ZA',
        'GR',
        'GE',
        'LA',
        'MA',
        'RS',
        'HR',
        'AL',
        'CR',
        'AQ',
        'MX',
        'SA',
        'IL',
        'KH',
        'KZ',
        'NZ',
        'PK',
        'PT',
        'CL',
        'EG',
      ]) {
        final path = CountryFlagIcon.assetPathForCode(code);
        expect(path, isNotNull, reason: 'Expected flag for $code');
        expect(File(path!).existsSync(), isTrue);
      }
    });

    testWidgets('renders SvgPicture for previously missing flags and globe for unknown', (
      tester,
    ) async {
      await AppI18n.ensureLoaded();
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                CountryFlagIcon(countryCode: 'ZA'),
                CountryFlagIcon(countryCode: 'GR'),
                CountryFlagIcon(countryCode: 'GE'),
                CountryFlagIcon(countryCode: 'RS'),
                CountryFlagIcon(countryCode: 'MX'),
                CountryFlagIcon(countryCode: 'SA'),
                CountryFlagIcon(countryCode: 'AQ'),
                CountryFlagIcon(countryCode: 'ZZ'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SvgPicture), findsNWidgets(7));
      expect(find.byIcon(Icons.public_rounded), findsOneWidget);
    });
  });
}
