import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dart_pdf_editor_app/update.dart';

/// The installers a release publishes for macOS and Windows. The update
/// service only offers a release that carries a file for its own platform, so
/// the fixtures need them (Linux is left out on purpose: tests on that
/// platform exercise a release with no matching file).
const _desktopAssets = {
  'dartpdf-macos.dmg': 'https://example.test/dartpdf-macos.dmg',
  'dartpdf-windows-installer.exe':
      'https://example.test/dartpdf-windows-installer.exe',
};

ReleaseInfo _release(
  String tag, {
  String notes = '',
  String html = '',
  Map<String, String>? assets,
}) =>
    ReleaseInfo(
      version: AppVersion.tryParse(tag)!,
      tagName: tag,
      name: tag,
      notes: notes,
      htmlUrl: html.isEmpty ? 'https://example.test/$tag' : html,
      assets: assets ?? _desktopAssets,
    );

/// A release with an explicit version, for tags the parser would otherwise
/// reject - used to prove the `app-v` tag filter, not the version parser.
ReleaseInfo _tagged(String tag, AppVersion version) => ReleaseInfo(
      version: version,
      tagName: tag,
      name: tag,
      notes: '',
      htmlUrl: 'https://example.test/$tag',
      assets: const {},
    );

UpdateService _service(
  String current, {
  required List<ReleaseInfo> releases,
  String currentBuildCommit = 'unknown',
  bool throwOnFetch = false,
  Duration checkInterval = const Duration(hours: 24),
  DateTime Function()? now,
  // Update checks are desktop-only, and widget/unit tests default to the
  // Android target platform, so pin a desktop platform unless a test overrides
  // it to exercise a mobile channel.
  TargetPlatform platform = TargetPlatform.macOS,
  bool storeManagedBuild = false,
  List<String> androidAbis = const ['arm64-v8a'],
}) =>
    UpdateService(
      currentVersion: current,
      currentBuildCommit: currentBuildCommit,
      checkInterval: checkInterval,
      now: now ?? DateTime.now,
      platform: platform,
      storeManagedBuild: storeManagedBuild,
      androidAbisFetcher: () async => androidAbis,
      fetcher: () async {
        if (throwOnFetch) throw Exception('offline');
        return releases;
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('AppVersion', () {
    test('parses tags with the app-v / v prefix and build metadata', () {
      expect(AppVersion.tryParse('app-v1.2.3'), const AppVersion(1, 2, 3));
      expect(AppVersion.tryParse('v2.0.1'), const AppVersion(2, 0, 1));
      expect(AppVersion.tryParse('1.2.2+5'), const AppVersion(1, 2, 2));
      expect(AppVersion.tryParse('1.4'), const AppVersion(1, 4, 0));
    });

    test('parses the rolling Android release markers and build identity', () {
      final release = ReleaseInfo.fromJson({
        'tag_name': dartPdfAndroidTag,
        'name': 'DartPDF Android latest',
        'body': '''
<!-- main-sha: abcdef1234567890abcdef1234567890abcdef12 -->
<!-- app-version: 3.1.1 -->
<!-- app-build: 42 -->
''',
        'html_url': 'https://example.test/android',
        'assets': [
          {
            'name': 'app-arm64-v8a.apk',
            'browser_download_url': 'https://example.test/app.apk',
            'size': 12345,
          },
        ],
      });

      expect(release, isNotNull);
      expect(release!.isAndroidUpdate, isTrue);
      expect(release.version, const AppVersion(3, 1, 1));
      expect(release.commitSha, 'abcdef1234567890abcdef1234567890abcdef12');
      expect(release.buildNumber, '42');
      expect(release.displayVersion, '3.1.1#42');
      expect(release.identity,
          '$dartPdfAndroidTag@abcdef1234567890abcdef1234567890abcdef12');
      expect(release.assetSizes['app-arm64-v8a.apk'], 12345);
    });

    test('rejects garbage', () {
      expect(AppVersion.tryParse('nightly'), isNull);
      expect(AppVersion.tryParse('pdf_cos-v1.2.1'), isNull);
      expect(AppVersion.tryParse(''), isNull);
    });

    test('Android detects a new rolling APK and selects the device ABI',
        () async {
      final android = ReleaseInfo(
        version: const AppVersion(1, 3, 0),
        tagName: dartPdfAndroidTag,
        name: 'DartPDF Android latest',
        notes: '',
        htmlUrl: 'https://example.test/android',
        assets: const {
          'app-arm64-v8a.apk': 'https://example.test/arm64.apk',
          'app-armeabi-v7a.apk': 'https://example.test/armv7.apk',
        },
        isAndroidUpdate: true,
        commitSha: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );
      final service = _service(
        '1.3.0',
        releases: [android],
        currentBuildCommit: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        platform: TargetPlatform.android,
        androidAbis: const ['armeabi-v7a', 'arm64-v8a'],
      );
      addTearDown(service.dispose);

      await service.checkForUpdates(force: true);

      expect(service.updateAvailable, isTrue);
      expect(service.latest, same(android));
      expect(service.downloadAssetName, 'app-armeabi-v7a.apk');
      expect(service.downloadUrl, 'https://example.test/armv7.apk');
    });

    test('Android prefers the single universal APK when available', () async {
      final android = ReleaseInfo(
        version: const AppVersion(6, 299, 2255),
        tagName: dartPdfAndroidTag,
        name: 'DartPDF Android latest',
        notes: '',
        htmlUrl: 'https://example.test/android',
        assets: const {
          'DartPDF-Android.apk': 'https://example.test/universal.apk',
          'app-arm64-v8a.apk': 'https://example.test/arm64.apk',
        },
        isAndroidUpdate: true,
        commitSha: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );
      final service = _service(
        '6.299.2245',
        releases: [android],
        platform: TargetPlatform.android,
      );
      addTearDown(service.dispose);

      await service.checkForUpdates(force: true);

      expect(service.updateAvailable, isTrue);
      expect(service.downloadAssetName, 'DartPDF-Android.apk');
      expect(service.downloadUrl, 'https://example.test/universal.apk');
    });

    test('Android does not offer the rolling APK already installed', () async {
      const commit = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      final android = ReleaseInfo(
        version: const AppVersion(1, 3, 0),
        tagName: dartPdfAndroidTag,
        name: 'DartPDF Android latest',
        notes: '',
        htmlUrl: 'https://example.test/android',
        assets: const {},
        isAndroidUpdate: true,
        commitSha: commit,
      );
      final service = _service(
        '1.3.0',
        releases: [android],
        currentBuildCommit: commit.substring(0, 7),
        platform: TargetPlatform.android,
      );
      addTearDown(service.dispose);

      await service.checkForUpdates(force: true);

      expect(service.status, UpdateStatus.upToDate);
      expect(service.updateAvailable, isFalse);
    });

    test('orders by major, then minor, then patch', () {
      expect(AppVersion.tryParse('1.2.3')! > AppVersion.tryParse('1.2.2')!,
          isTrue);
      expect(AppVersion.tryParse('1.3.0')! > AppVersion.tryParse('1.2.9')!,
          isTrue);
      expect(AppVersion.tryParse('2.0.0')! > AppVersion.tryParse('1.9.9')!,
          isTrue);
      expect(AppVersion.tryParse('1.2.2')! > AppVersion.tryParse('1.2.2')!,
          isFalse);
    });

    test('a final release outranks the same numbers as a pre-release', () {
      expect(
        AppVersion.tryParse('1.2.0')! > AppVersion.tryParse('1.2.0-rc.1')!,
        isTrue,
      );
    });

    test('exposes comparison operators, equality, and toString', () {
      final a = AppVersion.tryParse('1.2.3')!;
      final b = AppVersion.tryParse('1.2.4')!;
      expect(a < b, isTrue);
      expect(b >= a, isTrue);
      expect(a <= a, isTrue);
      expect(a == AppVersion.tryParse('1.2.3'), isTrue);
      expect(a.hashCode, AppVersion.tryParse('1.2.3')!.hashCode);
      expect(a.toString(), '1.2.3');
      expect(AppVersion.tryParse('1.2.0-rc.1')!.toString(), '1.2.0-rc.1');
    });
  });

  group('ReleaseInfo.fromJson', () {
    test('reads the version, notes, and asset download URLs', () {
      final release = ReleaseInfo.fromJson({
        'tag_name': 'app-v1.3.0',
        'name': 'DartPDF 1.3.0',
        'body': 'Shiny new things',
        'html_url': 'https://example.test/app-v1.3.0',
        'assets': [
          {
            'name': 'dartpdf-macos.dmg',
            'browser_download_url': 'https://example.test/dmg',
          },
        ],
      });
      expect(release, isNotNull);
      expect(release!.version, const AppVersion(1, 3, 0));
      expect(release.name, 'DartPDF 1.3.0');
      expect(release.notes, 'Shiny new things');
      expect(release.assets['dartpdf-macos.dmg'], 'https://example.test/dmg');
    });

    test('parses the rolling nightly markers and build identity', () {
      final release = ReleaseInfo.fromJson({
        'tag_name': dartPdfNightlyTag,
        'name': 'DartPDF nightly - 2026-07-29 (abcdef1)',
        'body': '''
Nightly build.
<!-- main-sha: abcdef1234567890abcdef1234567890abcdef12 -->
<!-- app-version: 3.1.1 -->
''',
        'assets': [
          {
            'name': 'dartpdf-nightly-windows-installer.exe',
            'browser_download_url': 'https://example.test/nightly.exe',
          },
        ],
      });

      expect(release, isNotNull);
      expect(release!.isNightly, isTrue);
      expect(release.version, const AppVersion(3, 1, 1));
      expect(release.commitSha, 'abcdef1234567890abcdef1234567890abcdef12');
      expect(release.displayVersion, 'nightly (abcdef1)');
      expect(
        release.identity,
        'app-nightly@abcdef1234567890abcdef1234567890abcdef12',
      );
    });

    test('reads asset byte sizes when present', () {
      final release = ReleaseInfo.fromJson({
        'tag_name': 'app-v1.3.0',
        'assets': [
          {
            'name': 'dartpdf-linux-x86_64.AppImage',
            'browser_download_url': 'https://example.test/appimage',
            'size': 12345,
          },
          {
            'name': 'nosize.zip',
            'browser_download_url': 'https://example.test/zip',
          },
        ],
      });
      expect(release!.assetSizes['dartpdf-linux-x86_64.AppImage'], 12345);
      // A missing/zero size is simply absent (no false integrity check).
      expect(release.assetSizes.containsKey('nosize.zip'), isFalse);
    });

    test('returns null for a non-version tag', () {
      expect(ReleaseInfo.fromJson({'tag_name': 'pdf_cos-v1.0.0'}), isNull);
      expect(ReleaseInfo.fromJson(const {}), isNull);
    });
  });

  group('UpdateService download asset resolution', () {
    ReleaseInfo linuxRelease() => ReleaseInfo(
          version: const AppVersion(1, 3, 0),
          tagName: 'app-v1.3.0',
          name: 'app-v1.3.0',
          notes: '',
          htmlUrl: 'https://example.test/app-v1.3.0',
          assets: const {
            'dartpdf-linux-x86_64.AppImage': 'https://example.test/appimage',
          },
          assetSizes: const {'dartpdf-linux-x86_64.AppImage': 999},
        );

    test('exposes the platform artifact name and size', () async {
      final service = _service('1.2.0',
          releases: [linuxRelease()], platform: TargetPlatform.linux);
      await service.checkForUpdates(force: true);
      expect(service.downloadAssetName, 'dartpdf-linux-x86_64.AppImage');
      expect(service.downloadAssetSize, 999);
      expect(service.downloadUrl, 'https://example.test/appimage');
    });

    test('a release with no matching artifact is not offered', () async {
      // macOS has no asset in this Linux-only release: the service skips it
      // rather than offering an update the platform cannot install.
      final service = _service('1.2.0',
          releases: [linuxRelease()], platform: TargetPlatform.macOS);
      await service.checkForUpdates(force: true);
      expect(service.status, UpdateStatus.upToDate);
      expect(service.latest, isNull);
      expect(service.downloadAssetName, isNull);
      expect(service.downloadAssetSize, isNull);
      expect(service.downloadUrl, isNull);
    });
  });

  group('UpdateService.checkForUpdates', () {
    test('flags an update when a newer app release exists', () async {
      final service = _service('1.2.2', releases: [
        _release('app-v1.2.2'),
        _release('app-v1.3.0'),
        _tagged('v9.9.9', const AppVersion(9, 9, 9)), // not an app-v tag
      ]);
      await service.checkForUpdates();

      expect(service.status, UpdateStatus.updateAvailable);
      expect(service.updateAvailable, isTrue);
      expect(service.latest!.version, const AppVersion(1, 3, 0));
      expect(service.shouldNotify, isTrue);
    });

    test('reports up to date when nothing is newer', () async {
      final service = _service('1.3.0', releases: [
        _release('app-v1.2.2'),
        _release('app-v1.3.0'),
      ]);
      await service.checkForUpdates();

      expect(service.status, UpdateStatus.upToDate);
      expect(service.updateAvailable, isFalse);
      expect(service.shouldNotify, isFalse);
    });

    test('a non-app release tag is never mistaken for an app update', () async {
      final service = _service('1.2.2', releases: [
        _tagged('v2.0.0', const AppVersion(2, 0, 0)),
      ]);
      await service.checkForUpdates();

      expect(service.status, UpdateStatus.upToDate);
      expect(service.latest, isNull);
    });

    test('surfaces fetch failures without throwing', () async {
      final service = _service('1.2.2', releases: const [], throwOnFetch: true);
      await service.checkForUpdates();

      expect(service.status, UpdateStatus.failed);
      expect(service.error, isNotNull);
      expect(service.updateAvailable, isFalse);
    });

    test('throttles repeat checks but honours force', () async {
      var calls = 0;
      final service = UpdateService(
        currentVersion: '1.2.2',
        checkInterval: const Duration(hours: 24),
        platform: TargetPlatform.macOS,
        fetcher: () async {
          calls++;
          return [_release('app-v1.3.0')];
        },
      );

      await service.checkForUpdates();
      await service.checkForUpdates(); // within the interval: skipped
      expect(calls, 1);

      await service.checkForUpdates(force: true);
      expect(calls, 2);
    });

    test('dismiss silences the banner for that release only', () async {
      final service = _service('1.2.2', releases: [_release('app-v1.3.0')]);
      await service.checkForUpdates();
      expect(service.shouldNotify, isTrue);

      await service.dismiss();
      expect(service.shouldNotify, isFalse);
      expect(service.updateAvailable, isTrue); // still available, just quiet
    });

    test('nightly opt-in detects a new main commit at the same app version',
        () async {
      const newCommit = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      final nightly = ReleaseInfo(
        version: const AppVersion(1, 3, 0),
        tagName: dartPdfNightlyTag,
        name: 'DartPDF nightly',
        notes: '',
        htmlUrl: 'https://example.test/nightly',
        assets: const {
          'dartpdf-nightly-windows-installer.exe':
              'https://example.test/nightly.exe',
        },
        isNightly: true,
        commitSha: newCommit,
      );
      final service = _service(
        '1.3.0',
        releases: [nightly],
        currentBuildCommit: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        platform: TargetPlatform.windows,
      );
      addTearDown(service.dispose);

      // Stable is the default channel, so the rolling prerelease is ignored.
      await service.checkForUpdates(force: true);
      expect(service.updateAvailable, isFalse);

      await service.setNightlyUpdates(true);
      await service.checkForUpdates(force: true);
      expect(service.updateAvailable, isTrue);
      expect(service.latest, same(nightly));
      expect(
          service.downloadAssetName, 'dartpdf-nightly-windows-installer.exe');
      expect(service.downloadUrl, 'https://example.test/nightly.exe');
    });

    test('macOS opts into the nightly DMG; Linux has no nightly channel',
        () async {
      final nightly = ReleaseInfo(
        version: const AppVersion(1, 3, 0),
        tagName: dartPdfNightlyTag,
        name: 'DartPDF nightly',
        notes: '',
        htmlUrl: 'https://example.test/nightly',
        assets: const {
          'dartpdf-nightly-windows-installer.exe':
              'https://example.test/nightly.exe',
          'dartpdf-nightly-macos.dmg': 'https://example.test/nightly.dmg',
        },
        isNightly: true,
        commitSha: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );
      final service = _service(
        '1.3.0',
        releases: [nightly],
        currentBuildCommit: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      );
      addTearDown(service.dispose);
      expect(service.nightlySupported, isTrue);

      await service.setNightlyUpdates(true);
      await service.checkForUpdates(force: true);
      expect(service.latest, same(nightly));
      expect(service.downloadAssetName, 'dartpdf-nightly-macos.dmg');
      expect(service.downloadUrl, 'https://example.test/nightly.dmg');

      final linux = _service('1.3.0',
          releases: [nightly], platform: TargetPlatform.linux);
      addTearDown(linux.dispose);
      expect(linux.nightlySupported, isFalse);
      await linux.setNightlyUpdates(true);
      expect(linux.nightlyUpdates, isFalse);
    });

    test('an installed nightly does not offer its own rolling release',
        () async {
      const commit = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      final nightly = ReleaseInfo(
        version: const AppVersion(1, 3, 0),
        tagName: dartPdfNightlyTag,
        name: 'DartPDF nightly',
        notes: '',
        htmlUrl: 'https://example.test/nightly',
        assets: const {},
        isNightly: true,
        commitSha: commit,
      );
      final service = _service(
        '1.3.0',
        releases: [nightly],
        currentBuildCommit: commit.substring(0, 7),
        platform: TargetPlatform.windows,
      );
      addTearDown(service.dispose);

      await service.setNightlyUpdates(true);
      await service.checkForUpdates(force: true);
      expect(service.status, UpdateStatus.upToDate);
      expect(service.updateAvailable, isFalse);
    });

    test('dismissing one rolling nightly does not silence the next commit',
        () async {
      var commit = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      ReleaseInfo nightly() => ReleaseInfo(
            version: const AppVersion(1, 3, 0),
            tagName: dartPdfNightlyTag,
            name: 'DartPDF nightly',
            notes: '',
            htmlUrl: 'https://example.test/nightly',
            assets: const {
              'dartpdf-nightly-windows-installer.exe':
                  'https://example.test/nightly.exe',
            },
            isNightly: true,
            commitSha: commit,
          );
      final service = UpdateService(
        currentVersion: '1.3.0',
        currentBuildCommit: 'cccccccccccccccccccccccccccccccccccccccc',
        platform: TargetPlatform.windows,
        fetcher: () async => [nightly()],
      );
      addTearDown(service.dispose);

      await service.setNightlyUpdates(true);
      await service.checkForUpdates(force: true);
      await service.dismiss();
      expect(service.shouldNotify, isFalse);

      commit = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      await service.checkForUpdates(force: true);
      expect(service.shouldNotify, isTrue);
    });

    test('a newer stable version wins over an older rolling nightly', () async {
      final nightly = ReleaseInfo(
        version: const AppVersion(1, 3, 0),
        tagName: dartPdfNightlyTag,
        name: 'DartPDF nightly',
        notes: '',
        htmlUrl: 'https://example.test/nightly',
        assets: const {
              'dartpdf-nightly-windows-installer.exe':
                  'https://example.test/nightly.exe',
            },
        isNightly: true,
        commitSha: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );
      final stable = _release('app-v1.4.0');
      final service = _service(
        '1.3.0',
        releases: [nightly, stable],
        platform: TargetPlatform.windows,
      );
      addTearDown(service.dispose);

      await service.setNightlyUpdates(true);
      await service.checkForUpdates(force: true);
      expect(service.latest, same(stable));
      expect(service.latest!.version, const AppVersion(1, 4, 0));
    });

    test('nightly opt-in persists and resets the update throttle', () async {
      final now = DateTime(2026, 7, 29);
      SharedPreferences.setMockInitialValues({
        'dart_pdf_editor_app.update.lastChecked': now.millisecondsSinceEpoch,
      });
      final service = UpdateService(
        currentVersion: '1.3.0',
        platform: TargetPlatform.windows,
        now: () => now,
        fetcher: () async => const [],
      );
      addTearDown(service.dispose);

      await service.setNightlyUpdates(true);
      expect(service.nightlyUpdates, isTrue);

      final restored = UpdateService(
        currentVersion: '1.3.0',
        platform: TargetPlatform.windows,
        fetcher: () async => const [],
      );
      addTearDown(restored.dispose);
      await restored.ready;
      expect(restored.nightlyUpdates, isTrue);

      final store = await SharedPreferences.getInstance();
      expect(
        store.getBool('dart_pdf_editor_app.update.nightly'),
        isTrue,
      );
      expect(
        store.containsKey('dart_pdf_editor_app.update.lastChecked'),
        isFalse,
      );
    });
  });

  group('UpdateService.downloadUrl', () {
    final assets = {
      'dartpdf-macos.dmg': 'https://example.test/dmg',
      'dartpdf-windows-installer.exe': 'https://example.test/win-installer',
      'dartpdf-windows-x64.zip': 'https://example.test/win',
      'dartpdf-linux-x86_64.AppImage': 'https://example.test/appimage',
    };

    // Only the desktop builds resolve a download; mobile opts out of update
    // checks entirely (see UpdateService.supported).
    for (final scenario in [
      (platform: TargetPlatform.macOS, url: 'https://example.test/dmg'),
      (
        platform: TargetPlatform.windows,
        url: 'https://example.test/win-installer'
      ),
      (platform: TargetPlatform.linux, url: 'https://example.test/appimage'),
    ]) {
      test('points at the ${scenario.platform.name} artifact', () async {
        final service = _service(
          '1.2.2',
          releases: [_release('app-v1.3.0', assets: assets)],
          platform: scenario.platform,
        );
        await service.checkForUpdates();
        expect(service.downloadUrl, scenario.url);
      });
    }

    test('selects the matching Android ABI artifact', () async {
      final service = _service(
        '1.2.2',
        releases: [
          ReleaseInfo(
            version: const AppVersion(1, 3, 0),
            tagName: dartPdfAndroidTag,
            name: 'Android latest',
            notes: '',
            htmlUrl: 'https://example.test/android',
            assets: const {
              'app-arm64-v8a.apk': 'https://example.test/arm64.apk',
              'app-armeabi-v7a.apk': 'https://example.test/armv7.apk',
            },
            isAndroidUpdate: true,
            commitSha: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          ),
        ],
        currentBuildCommit: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        platform: TargetPlatform.android,
        androidAbis: const ['arm64-v8a'],
      );
      addTearDown(service.dispose);

      await service.checkForUpdates(force: true);

      expect(service.downloadAssetName, 'app-arm64-v8a.apk');
      expect(service.downloadUrl, 'https://example.test/arm64.apk');
    });

    test('falls back to the portable Windows bundle when no installer exists',
        () async {
      final service = _service(
        '1.2.2',
        releases: [
          _release(
            'app-v1.3.0',
            assets: const {
              'dartpdf-windows-portable.exe':
                  'https://example.test/win-portable',
              'dartpdf-windows-x64.zip': 'https://example.test/win-zip',
            },
          ),
        ],
        platform: TargetPlatform.windows,
      );
      await service.checkForUpdates();
      expect(service.downloadUrl, 'https://example.test/win-portable');
    });

    test('has no download when no asset matches the platform', () async {
      final service = _service(
        '1.2.2',
        releases: [
          _release('app-v1.3.0', html: 'https://example.test/page'),
        ],
        platform: TargetPlatform.linux,
      );
      await service.checkForUpdates();
      expect(service.latest, isNull);
      expect(service.downloadUrl, isNull);
    });
  });

  group('UpdateService.supported', () {
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      test('is on for the desktop ${platform.name} build', () {
        final service =
            _service('1.2.2', releases: const [], platform: platform);
        addTearDown(service.dispose);
        expect(service.supported, isTrue);
      });
    }

    test('is off for Linux installed from the Flatpak repository', () async {
      final service = _service(
        '1.2.2',
        releases: [_release('app-v1.3.0')],
        platform: TargetPlatform.linux,
        storeManagedBuild: true,
      );
      addTearDown(service.dispose);

      expect(service.supported, isFalse);
      await service.checkForUpdates(force: true);
      expect(service.status, UpdateStatus.idle);
      expect(service.updateAvailable, isFalse);
    });

    test('is off for Linux installed from the Snap Store', () async {
      final service = _service(
        '1.2.2',
        releases: [_release('app-v1.3.0')],
        platform: TargetPlatform.linux,
        storeManagedBuild: true,
      );
      addTearDown(service.dispose);

      expect(service.supported, isFalse);
      await service.checkForUpdates(force: true);
      expect(service.status, UpdateStatus.idle);
      expect(service.updateAvailable, isFalse);
    });

    test('is on for the sideloaded Android build', () {
      final service = _service(
        '1.2.2',
        releases: const [],
        platform: TargetPlatform.android,
      );
      addTearDown(service.dispose);
      expect(service.supported, isTrue);
    });

    test('is off for the store-distributed iOS build', () {
      final service =
          _service('1.2.2', releases: const [], platform: TargetPlatform.iOS);
      addTearDown(service.dispose);
      expect(service.supported, isFalse);
    });

    test('checkForUpdates is a no-op on iOS', () async {
      final service = _service(
        '1.2.2',
        releases: [_release('app-v1.3.0')],
        platform: TargetPlatform.iOS,
      );
      addTearDown(service.dispose);
      await service.checkForUpdates(force: true);
      expect(service.status, UpdateStatus.idle);
      expect(service.updateAvailable, isFalse);
      expect(service.shouldNotify, isFalse);
    });
  });

  group('UpdateService default GitHub fetcher', () {
    test('parses the releases response and resolves a platform download',
        () async {
      late http.Request captured;
      final service = UpdateService(
        currentVersion: '1.2.2',
        platform: TargetPlatform.macOS,
        clientFactory: () => MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode([
              {
                'tag_name': 'app-v1.3.0',
                'name': 'DartPDF 1.3.0',
                'body': 'notes',
                'html_url': 'https://example.test/app-v1.3.0',
                'assets': [
                  {
                    'name': 'dartpdf-macos.dmg',
                    'browser_download_url': 'https://example.test/dmg',
                  },
                ],
              },
              {'tag_name': 'pdf_cos-v9.9.9'}, // dropped by fromJson
            ]),
            200,
          );
        }),
      );

      await service.checkForUpdates();

      expect(service.status, UpdateStatus.updateAvailable);
      expect(service.latest!.version, const AppVersion(1, 3, 0));
      expect(service.downloadUrl, 'https://example.test/dmg');
      // Hit the releases endpoint and identified itself (GitHub 403s without).
      expect(captured.url.host, 'api.github.com');
      expect(captured.url.path, '/repos/tesonepdf/dart-pdf/releases');
      expect(captured.headers['User-Agent'], isNotNull);
    });

    test('a non-200 response surfaces as a failed check', () async {
      final service = UpdateService(
        currentVersion: '1.2.2',
        platform: TargetPlatform.macOS,
        clientFactory: () =>
            MockClient((_) async => http.Response('rate limited', 403)),
      );

      await service.checkForUpdates();

      expect(service.status, UpdateStatus.failed);
      expect(service.error, isNotNull);
      expect(service.updateAvailable, isFalse);
    });

    test('nightly channel fetches the rolling release directly by tag',
        () async {
      final requested = <Uri>[];
      final service = UpdateService(
        currentVersion: '1.3.0',
        currentBuildCommit: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        platform: TargetPlatform.windows,
        clientFactory: () => MockClient((request) async {
          requested.add(request.url);
          if (request.url.path.endsWith('/releases')) {
            return http.Response('[]', 200);
          }
          if (request.url.path.endsWith('/releases/tags/app-nightly')) {
            return http.Response(
              jsonEncode({
                'tag_name': dartPdfNightlyTag,
                'name': 'DartPDF nightly',
                'body': '''
<!-- main-sha: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa -->
<!-- app-version: 1.3.0 -->
''',
                'html_url': 'https://example.test/nightly',
                'assets': [
                  {
                    'name': 'dartpdf-nightly-windows-installer.exe',
                    'browser_download_url': 'https://example.test/nightly.exe',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('not found', 404);
        }),
      );
      addTearDown(service.dispose);

      await service.setNightlyUpdates(true);
      await service.checkForUpdates(force: true);

      expect(
        requested.map((uri) => uri.path),
        contains('/repos/tesonepdf/dart-pdf/releases/tags/app-nightly'),
      );
      expect(service.updateAvailable, isTrue);
      expect(service.latest!.isNightly, isTrue);
      expect(
        service.downloadAssetName,
        'dartpdf-nightly-windows-installer.exe',
      );
    });

    test('Android fetches its rolling release and resolves the APK', () async {
      final requested = <Uri>[];
      final service = UpdateService(
        currentVersion: '1.3.0',
        currentBuildCommit: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        platform: TargetPlatform.android,
        androidAbisFetcher: () async => const ['arm64-v8a'],
        clientFactory: () => MockClient((request) async {
          requested.add(request.url);
          if (request.url.path.endsWith('/releases')) {
            return http.Response('[]', 200);
          }
          if (request.url.path.endsWith('/releases/tags/$dartPdfAndroidTag')) {
            return http.Response(
              jsonEncode({
                'tag_name': dartPdfAndroidTag,
                'name': 'DartPDF Android latest',
                'body': '''
<!-- main-sha: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa -->
<!-- app-version: 1.3.0 -->
''',
                'html_url': 'https://example.test/android',
                'assets': [
                  {
                    'name': 'app-arm64-v8a.apk',
                    'browser_download_url': 'https://example.test/arm64.apk',
                    'size': 4096,
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('not found', 404);
        }),
      );
      addTearDown(service.dispose);

      await service.checkForUpdates(force: true);

      expect(
          requested.map((uri) => uri.path),
          contains(
            '/repos/tesonepdf/dart-pdf/releases/tags/$dartPdfAndroidTag',
          ));
      expect(service.updateAvailable, isTrue);
      expect(service.downloadAssetName, 'app-arm64-v8a.apk');
      expect(service.downloadAssetSize, 4096);
      expect(service.downloadUrl, 'https://example.test/arm64.apk');
    });

    test('a non-list body is a failed check, not "up to date"', () async {
      final service = UpdateService(
        currentVersion: '1.2.2',
        platform: TargetPlatform.macOS,
        clientFactory: () =>
            MockClient((_) async => http.Response('{"message":"nope"}', 200)),
      );

      await service.checkForUpdates();

      expect(service.status, UpdateStatus.failed);
      expect(service.latest, isNull);
    });
  });

  group('Windows senza API di GitHub', () {
    final hash = List.filled(64, 'a').join();

    UpdateService windowsService({required http.Client Function() client}) =>
        UpdateService(
          currentVersion: '6.326.2118',
          currentBuildNumber: '502',
          platform: TargetPlatform.windows,
          architecture: 'x64',
          storeManagedBuild: false,
          clientFactory: client,
        );

    test('trova la build nuova da windows-files.json anche con l\'API bloccata',
        () async {
      var apiCalls = 0;
      final service = windowsService(
        client: () => MockClient((request) async {
          if (request.url.host == 'api.github.com') {
            apiCalls++;
            return http.Response('rate limit', 403);
          }
          if (request.url.path.endsWith('/windows-files.json')) {
            return http.Response(
              jsonEncode({
                'build': 503,
                'version': '6.326.2150',
                'files': [
                  {'path': 'dartpdf.exe', 'size': 10, 'sha256': hash},
                ],
              }),
              200,
            );
          }
          return http.Response('no', 404);
        }),
      );

      await service.checkForUpdates(force: true);

      expect(service.status, UpdateStatus.updateAvailable);
      expect(service.latest!.buildNumber, '503');
      expect(service.latest!.assets, contains('$hash.gz'));
      expect(service.downloadAssetName, 'windows-files.json');
      expect(apiCalls, 0);
    });

    test('con la stessa build non propone niente', () async {
      final service = UpdateService(
        currentVersion: '6.326.2150',
        currentBuildNumber: '503',
        platform: TargetPlatform.windows,
        architecture: 'x64',
        storeManagedBuild: false,
        clientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('/windows-files.json')) {
            return http.Response(
              jsonEncode({
                'build': 503,
                'version': '6.326.2150',
                'files': [
                  {'path': 'dartpdf.exe', 'size': 10, 'sha256': hash},
                ],
              }),
              200,
            );
          }
          return http.Response('no', 404);
        }),
      );

      await service.checkForUpdates(force: true);

      expect(service.status, UpdateStatus.upToDate);
    });
  });
  group('APK completo di una release', () {
    ReleaseInfo withNotes(String notes) => ReleaseInfo(
          version: const AppVersion(1, 0, 0),
          tagName: 't',
          name: 'n',
          notes: notes,
          htmlUrl: 'https://example.test',
          assets: const {},
        );

    test('in una release a patch non e\' la versione offerta', () {
      final release =
          withNotes('Build #735\n<!-- update-kind: patch -->\n<!-- app-build: 735 -->');
      expect(release.updateKind, 'patch');
      expect(release.fullApkIsCurrent, isFalse);
    });

    test('in una release completa lo e\'', () {
      final release = withNotes('Build #736\n<!-- update-kind: full -->');
      expect(release.fullApkIsCurrent, isTrue);
    });

    test('nelle note vecchie, senza il tipo, si tratta come completo', () {
      expect(withNotes('Build #700').fullApkIsCurrent, isTrue);
    });
  });
}
