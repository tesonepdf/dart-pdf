import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_info.dart' show AppInfo;
import 'devtools.dart';
import 'update_distribution_stub.dart'
    if (dart.library.io) 'update_distribution_io.dart';
import 'windows_files.dart'
    show WindowsFilesManifest, kWindowsFilesManifestName, kWindowsZipName;

/// The rolling GitHub prerelease populated by the nightly desktop workflow
/// (Windows + macOS).
const dartPdfNightlyTag = 'app-nightly';

/// The single GitHub release used by sideloaded Android builds.
// The prova (test) build points at its own release so the two apps never offer
// each other's updates (see .github/workflows/build.yml).
const dartPdfAndroidTag = String.fromEnvironment(
  'PDF_ANDROID_TAG',
  defaultValue: 'app-android-latest',
);

/// The single GitHub release used by the Windows build: one gzip file per
/// changed file (named by its SHA-256), the file list and the full zip.
const dartPdfWindowsTag = 'app-windows-latest';

/// A parsed semantic version (`major.minor.patch`), tolerant of the leading
/// `app-v` / `v` that the release tags carry, an optional `+build` metadata
/// suffix (ignored for ordering, per semver), and an optional `-prerelease`
/// label (a release *without* one always ranks above the same numbers *with*
/// one). Returns null from [tryParse] for anything it can't read, so callers
/// can degrade gracefully rather than crash on a malformed tag.
@immutable
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, {this.preRelease});

  final int major;
  final int minor;
  final int patch;

  /// The `-foo.1` label without its leading dash, or null for a final release.
  final String? preRelease;

  static final _pattern = RegExp(
    r'^(?:app-)?v?'
    r'(\d+)\.(\d+)(?:\.(\d+))?'
    r'(?:-([0-9A-Za-z.-]+))?'
    r'(?:\+[0-9A-Za-z.-]+)?$',
  );

  static AppVersion? tryParse(String raw) {
    final match = _pattern.firstMatch(raw.trim());
    if (match == null) return null;
    final pre = match.group(4);
    return AppVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3) ?? '0'),
      preRelease: (pre == null || pre.isEmpty) ? null : pre,
    );
  }

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    // Equal numbers: a final release outranks a pre-release of the same number.
    if (preRelease == null && other.preRelease == null) return 0;
    if (preRelease == null) return 1;
    if (other.preRelease == null) return -1;
    return preRelease!.compareTo(other.preRelease!);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;
  bool operator <(AppVersion other) => compareTo(other) < 0;
  bool operator >=(AppVersion other) => compareTo(other) >= 0;
  bool operator <=(AppVersion other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch &&
      other.preRelease == preRelease;

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease);

  @override
  String toString() {
    final base = '$major.$minor.$patch';
    return preRelease == null ? base : '$base-$preRelease';
  }
}

/// A GitHub release of the standalone app, parsed down to the fields the
/// updater needs: the version, where to read the notes, and the per-platform
/// download URLs keyed by asset file name.
@immutable
class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.tagName,
    required this.name,
    required this.notes,
    required this.htmlUrl,
    required this.assets,
    this.assetSizes = const {},
    this.isNightly = false,
    this.isAndroidUpdate = false,
    this.isWindowsUpdate = false,
    this.commitSha,
    this.buildNumber,
    this.versionText,
  });

  final AppVersion version;
  final String tagName;
  final String name;
  final String notes;
  final String htmlUrl;

  /// Asset file name → `browser_download_url`.
  final Map<String, String> assets;

  /// Asset file name → byte size, from the GitHub release metadata. Used to
  /// verify an in-app update download landed complete (a truncated download
  /// is rejected rather than written over the running install).
  final Map<String, int> assetSizes;

  /// Whether this is the rolling build produced from the tip of `main`.
  final bool isNightly;

  /// Whether this is the rolling APK release produced from the tip of `main`.
  final bool isAndroidUpdate;

  /// Whether this is the rolling Windows release produced from the tip of
  /// `main`.
  final bool isWindowsUpdate;

  /// Source commit recorded by a rolling release workflow, when present.
  final String? commitSha;

  /// CI build number recorded by a rolling release workflow, when present.
  final String? buildNumber;

  /// Version exactly as written in the release notes (e.g. `6.325.0931`):
  /// [AppVersion] holds integers and would drop the leading zero of the time.
  final String? versionText;

  /// Human-readable build label for update banners and buttons.
  String get displayVersion {
    // Numbered builds are shown as VERSION#BUILD (e.g. "6.325.1049#87").
    if (!isNightly && buildNumber != null) {
      return '${versionText ?? version}#$buildNumber';
    }
    final base = isNightly ? _nightlyDisplayVersion() : version.toString();
    return buildNumber == null ? base : '$base #$buildNumber';
  }

  String _nightlyDisplayVersion() {
    final sha = commitSha;
    final shortSha = sha?.substring(0, sha.length < 7 ? sha.length : 7);
    return shortSha == null || shortSha.isEmpty
        ? 'nightly'
        : 'nightly ($shortSha)';
  }

  /// Stable identity used by "Later". A rolling tag alone is insufficient:
  /// each rolling release reuses its tag, so include its source commit.
  String get identity =>
      (isNightly || isAndroidUpdate || isWindowsUpdate) && commitSha != null
          ? '$tagName@$commitSha'
          : (isWindowsUpdate && buildNumber != null)
              ? '$tagName#$buildNumber'
              : tagName;

  static final _commitMarker =
      RegExp(r'<!-- main-sha: ([0-9a-fA-F]{7,40}) -->');
  static final _versionMarker =
      RegExp(r'<!-- app-version: ([0-9A-Za-z.+-]+) -->');
  static final _buildMarker = RegExp(r'<!-- app-build: (\d+) -->');
  static final _kindMarker = RegExp(r'<!-- update-kind: (patch|full) -->');
  static final _anyMarker = RegExp(r'<!--.*?-->');

  /// "patch" o "full", come scritto dalla build nelle note; null nelle note vecchie.
  String? get updateKind => _kindMarker.firstMatch(notes)?.group(1);

  /// Vero se l'APK completo sulla release e' proprio questa versione. In una
  /// release "patch" l'APK intero resta quello della build di base delle
  /// patch, piu' vecchio: scaricarlo e installarlo sopra la versione in uso e'
  /// un declassamento e Android lo rifiuta ("App non installata").
  bool get fullApkIsCurrent => updateKind != 'patch';

  /// Il testo leggibile delle note (cosa cambia e tipo di aggiornamento), senza
  /// l'intestazione "Build #N" e senza i marcatori. Vuoto nelle note vecchie.
  String get updateSummary {
    if (!notes.contains('Cosa cambia:')) return '';
    return notes
        .replaceAll(_anyMarker, '')
        .split('\n')
        .where((l) => l.trim().isNotEmpty && !l.startsWith('Build #'))
        .join('\n')
        .trim();
  }

  /// Builds a release from one element of the GitHub `/releases` array,
  /// returning null when the tag isn't a parseable version (so non-app tags
  /// and malformed entries are simply skipped).
  static ReleaseInfo? fromJson(Map<String, dynamic> json) {
    if (json['draft'] == true) return null;
    final tag = json['tag_name'] as String?;
    // The Android release is now a normal release (not a pre-release), but
    // older builds published it as a pre-release: keep letting it pass here so
    // the check works in both cases - dropping it made every update check say
    // "up to date".
    if (json['prerelease'] == true &&
        tag != dartPdfNightlyTag &&
        tag != dartPdfAndroidTag &&
        tag != dartPdfWindowsTag) {
      return null;
    }
    if (tag == null) return null;
    final notes = (json['body'] as String?)?.trim() ?? '';
    final isNightly = tag == dartPdfNightlyTag;
    final isAndroidUpdate = tag == dartPdfAndroidTag;
    final isWindowsUpdate = tag == dartPdfWindowsTag;
    final version = AppVersion.tryParse(tag) ??
        (isNightly || isAndroidUpdate || isWindowsUpdate
            ? AppVersion.tryParse(
                _versionMarker.firstMatch(notes)?.group(1) ?? '')
            : null);
    if (version == null) return null;
    final commitSha = _commitMarker.firstMatch(notes)?.group(1)?.toLowerCase();
    final assets = <String, String>{};
    final assetSizes = <String, int>{};
    final rawAssets = json['assets'];
    if (rawAssets is List) {
      for (final asset in rawAssets) {
        if (asset is! Map) continue;
        final name = asset['name'];
        final url = asset['browser_download_url'];
        if (name is String &&
            url is String &&
            (asset['state'] == null || asset['state'] == 'uploaded') &&
            !(asset['size'] is num && (asset['size'] as num) <= 0)) {
          assets[name] = url;
          final size = asset['size'];
          if (size is int && size > 0) assetSizes[name] = size;
        }
      }
    }
    return ReleaseInfo(
      version: version,
      tagName: tag,
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : tag,
      notes: notes,
      htmlUrl: (json['html_url'] as String?) ?? '',
      assets: assets,
      assetSizes: assetSizes,
      isNightly: isNightly,
      isAndroidUpdate: isAndroidUpdate,
      isWindowsUpdate: isWindowsUpdate,
      commitSha: commitSha,
      buildNumber: _buildMarker.firstMatch(notes)?.group(1),
      versionText: _versionMarker.firstMatch(notes)?.group(1),
    );
  }
}

/// When the app checks for updates by itself (Settings > Updates).
enum UpdateCheckMode {
  /// At every launch and whenever the app returns to the foreground.
  everyOpen,

  /// Only when the app starts from scratch.
  startOnly,

  /// Never automatically: only the "Check now" button.
  manual,
}

/// Where an update check stands. Drives both the Settings UI and the
/// startup banner.
enum UpdateStatus {
  /// No check has run yet.
  idle,

  /// A check is in flight.
  checking,

  /// The running build is the newest released.
  upToDate,

  /// A newer release exists ([UpdateService.latest] holds it).
  updateAvailable,

  /// The check failed (offline, rate-limited, malformed response).
  failed,
}

/// Returns the releases for the repository, newest first. Injected in tests to
/// avoid real network; production uses [UpdateService]'s GitHub fetcher.
typedef ReleaseFetcher = Future<List<ReleaseInfo>> Function();

typedef AndroidAbisFetcher = Future<List<String>> Function();

/// Checks GitHub Releases for a newer standalone-app build and exposes the
/// result as a [ChangeNotifier] so the Settings panel and the startup banner
/// can both react.
///
/// Android downloads are confirmed by Android's package installer; desktop
/// updates use the platform-specific apply or hand-off flow. [downloadUrl]
/// resolves to the artifact for the current platform (falling back to the
/// release page).
///
/// Mirrors [RecentsStore]'s graceful degradation: when `shared_preferences`
/// is unavailable (widget tests) the throttle/dismissal state simply lives in
/// memory, so the UI stays deterministic with no mocking.
class UpdateService extends ChangeNotifier {
  UpdateService({
    required this.currentVersion,
    this.currentBuildCommit = 'unknown',
    this.currentBuildNumber = '',
    this.repoOwner = AppInfo.repositoryOwner,
    this.repoName = AppInfo.repositoryName,
    this.tagPrefix = 'app-v',
    this.nightlyTag = dartPdfNightlyTag,
    ReleaseFetcher? fetcher,
    AndroidAbisFetcher? androidAbisFetcher,
    http.Client Function()? clientFactory,
    Duration checkInterval = const Duration(minutes: 1),
    DateTime Function() now = DateTime.now,
    TargetPlatform? platform,
    String? architecture,
    bool? storeManagedBuild,
  })  : _fetcher = fetcher,
        _androidAbisFetcher = androidAbisFetcher ?? defaultAndroidSupportedAbis,
        _clientFactory = clientFactory ?? http.Client.new,
        _checkInterval = checkInterval,
        _now = now,
        _platform = platform,
        _architecture = architecture ?? defaultUpdateArchitecture,
        _storeManagedBuild =
            storeManagedBuild ?? defaultStoreManagedUpdateChannel {
    _restored = _restore();
  }

  /// The running build's version (from `AppInfo.version`). Mutable so the host
  /// can refresh it once `package_info` resolves the real build version, in
  /// case the service was built against the compile-time fallback.
  String currentVersion;

  /// Git commit stamped into the running binary with `PDF_BUILD_COMMIT`.
  /// Rolling builds use this to avoid offering the exact build already
  /// installed even though they share one release tag.
  final String currentBuildCommit;

  /// Progressive CI build number (the `#N` after the version) of the running
  /// binary. It is the authoritative ordering for rolling builds: when both
  /// the release and the running app carry one, only it decides.
  String currentBuildNumber;

  final String repoOwner;
  final String repoName;

  /// Only releases whose tag starts with this prefix are considered, so the
  /// per-package pub.dev release tags in the same repo are ignored.
  final String tagPrefix;

  /// Exact tag of the rolling nightly prerelease.
  final String nightlyTag;

  final ReleaseFetcher? _fetcher;
  final AndroidAbisFetcher _androidAbisFetcher;
  final http.Client Function() _clientFactory;
  final Duration _checkInterval;
  final DateTime Function() _now;
  final TargetPlatform? _platform;
  final String _architecture;
  final bool _storeManagedBuild;

  static const _lastCheckedKey = 'dart_pdf_editor_app.update.lastChecked';
  static const _dismissedKey = 'dart_pdf_editor_app.update.dismissedTag';
  static const _skippedKey = 'dart_pdf_editor_app.update.skippedIdentities';
  static const _nightlyKey = 'dart_pdf_editor_app.update.nightly';
  static const _modeKey = 'dart_pdf_editor_app.update.mode';

  UpdateStatus _status = UpdateStatus.idle;
  UpdateStatus get status => _status;

  ReleaseInfo? _latest;

  /// The newest release found by the last check: the available update when
  /// [status] is [UpdateStatus.updateAvailable], otherwise the current
  /// release (for display) when known.
  ReleaseInfo? get latest => _latest;

  Object? _error;
  Object? get error => _error;

  DateTime? _lastChecked;
  DateTime? get lastChecked => _lastChecked;

  String? _dismissedTag;
  final Set<String> _skippedIdentities = {};

  /// Skipped updates remain available in Settings for an explicit install.
  bool get isVersionSkipped =>
      _latest != null && _skippedIdentities.contains(_latest!.identity);
  bool _nightlyUpdates = false;
  UpdateCheckMode _checkMode = UpdateCheckMode.everyOpen;

  /// When the app checks on its own (persisted).
  UpdateCheckMode get checkMode => _checkMode;

  /// Whether an automatic check is allowed now: [resume] is true when the app
  /// comes back to the foreground, false at a cold start.
  bool autoCheckAllowed({required bool resume}) => switch (_checkMode) {
        UpdateCheckMode.everyOpen => true,
        UpdateCheckMode.startOnly => !resume,
        UpdateCheckMode.manual => false,
      };

  Future<void> setCheckMode(UpdateCheckMode mode) async {
    await _restored;
    if (mode == _checkMode) return;
    _checkMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_modeKey, mode.name);
    } catch (_) {
      // No storage - keep the in-memory choice for this session.
    }
  }

  List<String> _androidAbis = const [];
  Future<void> _restored = Future.value();

  /// Completes when persisted throttle, dismissal, and channel state is ready.
  Future<void> get ready => _restored;

  TargetPlatform get _targetPlatform => _platform ?? defaultTargetPlatform;

  /// Whether update checks make sense on this platform.
  ///
  /// Desktop builds and sideloaded Android builds are distributed as direct
  /// downloads from GitHub Releases. Web and iOS opt out:
  ///
  /// * The web build is always served fresh (and an installed PWA refreshes
  ///   through its service worker), so there is nothing to check.
  /// * iOS builds update through the App Store, where a GitHub release may
  ///   precede review. Android APK builds use the rolling GitHub release and
  ///   the Android package installer, which still asks the user to confirm.
  /// * Flatpak and Snap builds update through their package repositories.
  ///   Offering a parallel AppImage download would bypass that package
  ///   manager and leave two competing installations on the machine.
  ///
  /// This is an instance getter (not static) so the injected [platform] is
  /// honoured and the gate is testable.
  bool get supported {
    if (kIsWeb || _storeManagedBuild) return false;
    return switch (_targetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux =>
        true,
      _ => false,
    };
  }

  /// Whether this platform has a nightly artifact and can opt into the channel.
  bool get nightlySupported =>
      supported &&
      (_targetPlatform == TargetPlatform.windows ||
          _targetPlatform == TargetPlatform.macOS);

  /// Whether rolling builds from `main` participate in update checks.
  bool get nightlyUpdates => _nightlyUpdates && nightlySupported;

  /// Switches update channel and clears the cross-channel throttle so the new
  /// channel can be checked immediately. The Settings UI follows this with a
  /// forced check; startup checks pick up the persisted value through [ready].
  Future<void> setNightlyUpdates(bool value) async {
    await _restored;
    final enabled = value && nightlySupported;
    if (enabled == _nightlyUpdates) return;
    _nightlyUpdates = enabled;
    _status = UpdateStatus.idle;
    _latest = null;
    _error = null;
    _lastChecked = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_nightlyKey, enabled);
      await prefs.remove(_lastCheckedKey);
    } catch (_) {
      // No storage - keep the in-memory choice for this session.
    }
  }

  AppVersion? get _current => AppVersion.tryParse(currentVersion);

  /// True when a strictly newer release was found.
  bool get updateAvailable =>
      _status == UpdateStatus.updateAvailable && _latest != null;

  /// True when the user already chose "Later" for exactly this release.
  bool get isDismissed =>
      _latest != null && _latest!.identity == _dismissedTag;

  /// True when the user should be nudged about [latest]: an update is available
  /// and they haven't already dismissed this exact release.
  bool get shouldNotify =>
      updateAvailable &&
      !isVersionSkipped &&
      _latest!.identity != _dismissedTag;

  /// The GitHub endpoint used by the default fetcher.
  Uri get releasesUri => Uri.https(
        'api.github.com',
        '/repos/$repoOwner/$repoName/releases',
        const {'per_page': '30'},
      );

  /// Direct endpoint for the rolling release. GitHub orders `/releases` by
  /// creation time, not by later asset/body edits, so a long-lived rolling
  /// release eventually falls out of the first page unless fetched by tag.
  Uri get nightlyReleaseUri => Uri.https(
        'api.github.com',
        '/repos/$repoOwner/$repoName/releases/tags/$nightlyTag',
      );

  /// The compatible published artifact, never a release-page fallback.
  /// Failed checks and non-newer releases cannot initiate a download.
  String? get downloadUrl {
    final release = _latest;
    if (!updateAvailable || !supported || release == null) return null;
    final name = _platformAssetName(release.assets);
    final asset = name == null ? null : release.assets[name];
    return asset;
  }

  /// The file name of the platform artifact for [latest], or null when there
  /// is no compatible artifact. The
  /// in-app installer needs the name to decide how to apply the update and
  /// where to stage the download.
  String? get downloadAssetName {
    final release = _latest;
    if (release == null) return null;
    return _platformAssetName(release.assets);
  }

  /// The expected byte size of [downloadAssetName], when GitHub reported one,
  /// for verifying an in-app download landed complete.
  int? get downloadAssetSize {
    final release = _latest;
    final name = downloadAssetName;
    if (release == null || name == null) return null;
    return release.assetSizes[name];
  }

  /// Windows: the full zip of the latest build, offered in the browser when
  /// the file-by-file update cannot run.
  String? get windowsZipUrl => _latest?.assets[kWindowsZipName];

  /// Queries GitHub for a newer release. Throttled to [_checkInterval] unless
  /// [force] is set (the Settings "Check now" button forces). Never throws -
  /// failures land in [status]/[error].
  Future<void> checkForUpdates({bool force = false}) async {
    if (!supported || _status == UpdateStatus.checking) return;
    await _restored;
    if (!force && _withinThrottle()) return;

    _status = UpdateStatus.checking;
    _latest = null;
    _error = null;
    notifyListeners();

    try {
      if (_targetPlatform == TargetPlatform.android) {
        _androidAbis = await _androidAbisFetcher();
      }
      final releases = await (_fetcher ?? _fetchFromGitHub)();
      _lastChecked = _now();
      unawaited(_persistLastChecked());
      final current = _current;
      final stableReleases = releases
          .where(
            (r) =>
                r.tagName.startsWith(tagPrefix) &&
                r.version.preRelease == null &&
                _platformAssetName(r.assets) != null,
          )
          .toList()
        ..sort((a, b) => b.version.compareTo(a.version));
      final androidReleases = releases.where((r) => r.isAndroidUpdate).toList();
      final windowsReleases = releases
          .where((r) => r.isWindowsUpdate && _platformAssetName(r.assets) != null)
          .toList();
      ReleaseInfo? newest;
      if (_targetPlatform == TargetPlatform.android) {
        newest = androidReleases.isEmpty ? null : androidReleases.first;
      } else if (_targetPlatform == TargetPlatform.windows &&
          windowsReleases.isNotEmpty) {
        // The rolling Windows release (updated file by file) comes first.
        newest = windowsReleases.first;
      } else {
        newest = stableReleases.isEmpty ? null : stableReleases.first;
      }
      if (nightlyUpdates) {
        final nightlies = releases
            .where(
              (r) =>
                  r.tagName == nightlyTag &&
                  _platformAssetName(r.assets) != null,
            )
            .toList();
        if (nightlies.isNotEmpty) {
          final nightly = nightlies.first;
          // A final release with a higher app version wins. At the same app
          // version the nightly is newer by source commit, so prefer it.
          if (newest == null || nightly.version >= newest.version) {
            newest = nightly;
          }
        }
      }
      if (newest != null && current != null && _isNewer(newest, current)) {
        _latest = newest;
        _status = UpdateStatus.updateAvailable;
      } else {
        _latest = newest;
        _status = UpdateStatus.upToDate;
      }
    } catch (e) {
      AppDevTools.instance.addLog(
        'update check failed: $e',
        level: DevLogLevel.error,
      );
      _error = e;
      _status = UpdateStatus.failed;
    }
    notifyListeners();
  }

  /// Suppresses the startup banner for [latest] until a newer release ships.
  Future<void> dismiss() async {
    final identity = _latest?.identity;
    if (identity == null) return;
    _dismissedTag = identity;
    notifyListeners();
    await _persistDismissed(identity);
  }

  /// Suppresses this release across restarts and across app updates (the
  /// choice is saved on the device); a newer release asks again. Settings
  /// still permits installing.
  Future<void> skipVersion() async {
    await _restored;
    final identity = _latest?.identity;
    if (!updateAvailable || identity == null) return;
    _skippedIdentities.add(identity);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_skippedKey, _skippedIdentities.toList());
    } catch (_) {
      // Storage unavailable: suppress for this session, as with Later.
    }
  }

  bool _isNewer(ReleaseInfo release, AppVersion current) {
    final releaseBuild = int.tryParse(release.buildNumber ?? '');
    final runningBuild = int.tryParse(currentBuildNumber.trim());
    if (releaseBuild != null && runningBuild != null) {
      return releaseBuild > runningBuild;
    }
    final versionOrder = release.version.compareTo(current);
    if (versionOrder != 0) return versionOrder > 0;
    if (!release.isNightly &&
        !release.isAndroidUpdate &&
        !release.isWindowsUpdate) {
      return false;
    }
    return !_sameCommit(release.commitSha, currentBuildCommit);
  }

  static bool _sameCommit(String? a, String? b) {
    if (a == null || b == null) return false;
    final left = a.trim().toLowerCase();
    final right = b.trim().toLowerCase();
    final hex = RegExp(r'^[0-9a-f]{7,40}$');
    if (!hex.hasMatch(left) || !hex.hasMatch(right)) return false;
    return left == right || left.startsWith(right) || right.startsWith(left);
  }

  bool _withinThrottle() {
    final last = _lastChecked;
    return last != null && _now().difference(last) < _checkInterval;
  }

  String? _platformAssetName(Map<String, String> assets) {
    if (assets.isEmpty) return null;
    // Unqualified macOS DMGs are universal; Windows installers are x64.
    // Unknown architectures fail closed rather than offering emulated builds.
    if (_targetPlatform != TargetPlatform.android &&
        _architecture != 'x64' &&
        _architecture != 'arm64') {
      return null;
    }
    final nightly = nightlyUpdates ? 'nightly-' : '';
    final patterns = switch (_targetPlatform) {
      TargetPlatform.macOS => [
          'dartpdf-${nightly}macos-$_architecture.dmg',
          'dartpdf-${nightly}macos.dmg',
          'dartpdf-macos-$_architecture.dmg',
          'dartpdf-macos.dmg',
        ],
      TargetPlatform.windows => [
          if (_architecture == 'x64') kWindowsFilesManifestName,
          'dartpdf-${nightly}windows-$_architecture-installer.exe',
          'dartpdf-windows-$_architecture-installer.exe',
          if (_architecture == 'x64') ...[
            'dartpdf-${nightly}windows-installer.exe',
            'dartpdf-windows-installer.exe',
            'dartpdf-windows-portable.exe',
          ],
          'dartpdf-${nightly}windows-$_architecture.zip',
          'dartpdf-windows-$_architecture.zip',
        ],
      TargetPlatform.linux => [
          'dartpdf-linux-${_architecture == 'x64' ? 'x86_64' : 'aarch64'}.AppImage',
          'dartpdf-linux-$_architecture.tar.gz',
        ],
      TargetPlatform.android => _androidApkPatterns(),
      // iOS does not distribute installable GitHub artifacts.
      _ => const <String>[],
    };
    for (final name in patterns) {
      final url = Uri.tryParse(assets[name] ?? '');
      if (url != null &&
          url.scheme == 'https' &&
          url.host.isNotEmpty &&
          url.userInfo.isEmpty) {
        return name;
      }
    }
    return null;
  }

  List<String> _androidApkPatterns() {
    const namesByAbi = {
      'arm64-v8a': 'app-arm64-v8a.apk',
      'armeabi-v7a': 'app-armeabi-v7a.apk',
      'x86_64': 'app-x86_64.apk',
    };
    return [
      'DartPDF-Android.apk',
      for (final abi in _androidAbis)
        if (namesByAbi[abi] case final name?) name,
    ];
  }

  /// La release Windows letta da `windows-files.json` (download semplice da
  /// github.com, senza API): numero di build, versione e un indirizzo per ogni
  /// file. Null se non si riesce a leggerla.
  Future<ReleaseInfo?> _fetchWindowsManifestRelease(http.Client client) async {
    try {
      final base = 'https://github.com/$repoOwner/$repoName'
          '/releases/download/$dartPdfWindowsTag';
      final response = await client.get(
        Uri.parse('$base/$kWindowsFilesManifestName'),
        headers: const {'User-Agent': 'DartPDF-update-checker'},
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final manifest =
          WindowsFilesManifest.tryParse(utf8.decode(response.bodyBytes));
      if (manifest == null || manifest.files.isEmpty || manifest.build <= 0) {
        return null;
      }
      final version = AppVersion.tryParse(manifest.version);
      if (version == null) return null;
      final assets = <String, String>{
        kWindowsFilesManifestName: '$base/$kWindowsFilesManifestName',
        kWindowsZipName: '$base/$kWindowsZipName',
        for (final f in manifest.files) f.assetName: '$base/${f.assetName}',
      };
      return ReleaseInfo(
        version: version,
        tagName: dartPdfWindowsTag,
        name: 'DartPDF Windows ${manifest.version}#${manifest.build}',
        notes: 'Build #${manifest.build}',
        htmlUrl: 'https://github.com/$repoOwner/$repoName'
            '/releases/tag/$dartPdfWindowsTag',
        assets: assets,
        isWindowsUpdate: true,
        buildNumber: '${manifest.build}',
        versionText: manifest.version,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<ReleaseInfo>> _fetchFromGitHub() async {
    final client = _clientFactory();
    const headers = {
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
      // GitHub rejects API requests that don't identify themselves.
      'User-Agent': 'DartPDF-update-checker',
    };
    try {
      final releases = <ReleaseInfo>[];
      Object? listError;
      // Windows: l'elenco dei file della release e' un download semplice, che
      // non conta nel limite di richieste dell'API di GitHub (60 l'ora per
      // indirizzo): e' la strada principale, l'API resta solo per il canale
      // nightly e come ripiego.
      ReleaseInfo? windowsRelease;
      if (_targetPlatform == TargetPlatform.windows) {
        windowsRelease = await _fetchWindowsManifestRelease(client);
        if (windowsRelease != null && !nightlyUpdates) return [windowsRelease];
      }
      try {
        final response = await client
            .get(releasesUri, headers: headers)
            .timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) {
          throw http.ClientException(
            'GitHub returned HTTP ${response.statusCode}',
            releasesUri,
          );
        }
        final decoded = jsonDecode(response.body);
        if (decoded is! List) {
          throw const FormatException('Expected a GitHub release list');
        }
        releases.addAll(decoded
            .whereType<Map>()
            .map((e) => ReleaseInfo.fromJson(e.cast<String, dynamic>()))
            .whereType<ReleaseInfo>());
        if (nightlyUpdates) {
          final nightlyResponse = await client
              .get(nightlyReleaseUri, headers: headers)
              .timeout(const Duration(seconds: 15));
          // Before the first workflow run there simply is no nightly release.
          if (nightlyResponse.statusCode != 404) {
            if (nightlyResponse.statusCode != 200) {
              throw http.ClientException(
                'GitHub returned HTTP ${nightlyResponse.statusCode}',
                nightlyReleaseUri,
              );
            }
            final nightlyJson = jsonDecode(nightlyResponse.body);
            if (nightlyJson is Map) {
              final nightly = ReleaseInfo.fromJson(
                nightlyJson.cast<String, dynamic>(),
              );
              if (nightly != null) {
                releases.removeWhere((r) => r.tagName == nightly.tagName);
                releases.add(nightly);
              }
            }
          }
        }
      } catch (e) {
        listError = e;
      }
      final fromManifest = windowsRelease;
      if (fromManifest != null) {
        releases.removeWhere((r) => r.tagName == fromManifest.tagName);
        releases.add(fromManifest);
        listError = null;
      }
      if (_targetPlatform == TargetPlatform.android) {
        // The release's own info file is a plain download, so it does not
        // count against GitHub's API rate limit (the usual reason the check
        // fails on a phone); the API is the fallback.
        ReleaseInfo? androidRelease;
        try {
          final infoUri = Uri.https(
            'github.com',
            '/$repoOwner/$repoName/releases/download/$dartPdfAndroidTag/release-info.json',
          );
          final infoResponse = await client
              .get(infoUri, headers: headers)
              .timeout(const Duration(seconds: 15));
          if (infoResponse.statusCode == 200) {
            final infoJson = jsonDecode(infoResponse.body);
            if (infoJson is Map) {
              androidRelease =
                  ReleaseInfo.fromJson(infoJson.cast<String, dynamic>());
            }
          }
        } catch (_) {
          androidRelease = null;
        }
        if (androidRelease == null) {
          final androidUri = Uri.https(
            'api.github.com',
            '/repos/$repoOwner/$repoName/releases/tags/$dartPdfAndroidTag',
          );
          final androidResponse =
              await client.get(androidUri, headers: headers);
          if (androidResponse.statusCode != 404) {
            if (androidResponse.statusCode != 200) {
              throw http.ClientException(
                'GitHub returned HTTP ${androidResponse.statusCode}',
                androidUri,
              );
            }
            final androidJson = jsonDecode(androidResponse.body);
            if (androidJson is Map) {
              androidRelease =
                  ReleaseInfo.fromJson(androidJson.cast<String, dynamic>());
            }
          }
        }
        if (androidRelease != null) {
          releases.removeWhere((r) => r.tagName == androidRelease!.tagName);
          releases.add(androidRelease);
        } else if (listError != null) {
          throw listError;
        }
      } else if (listError != null) {
        throw listError;
      }
      return releases;
    } finally {
      client.close();
    }
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_lastCheckedKey);
      if (last != null) {
        _lastChecked = DateTime.fromMillisecondsSinceEpoch(last);
      }
      _dismissedTag = prefs.getString(_dismissedKey);
      _skippedIdentities.addAll(prefs.getStringList(_skippedKey) ?? const []);
      _nightlyUpdates =
          (prefs.getBool(_nightlyKey) ?? false) && nightlySupported;
      final savedMode = prefs.getString(_modeKey);
      _checkMode = UpdateCheckMode.values.firstWhere(
        (m) => m.name == savedMode,
        orElse: () => UpdateCheckMode.everyOpen,
      );
      notifyListeners();
    } catch (_) {
      // No storage (tests) - keep the in-memory defaults.
    }
  }

  Future<void> _persistLastChecked() async {
    final last = _lastChecked;
    if (last == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_lastCheckedKey, last.millisecondsSinceEpoch);
    } catch (_) {
      // No storage - nothing to persist.
    }
  }

  Future<void> _persistDismissed(String tag) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_dismissedKey, tag);
    } catch (_) {
      // No storage - nothing to persist.
    }
  }
}
