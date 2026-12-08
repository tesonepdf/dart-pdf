import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'build_channel.dart';

/// Static product identity, surfaced in the About box.
///
/// [version] is loaded from the build artifact by [load] (called once at
/// startup), so it always matches the version stamped into the release from
/// `app/pubspec.yaml` - no hardcoded constant to drift. The fallback below is
/// only used if [load] hasn't run or `PackageInfo` is unavailable.
class AppInfo {
  static const name = 'DartPDF';
  static const tagline = 'A fully native Flutter PDF editor';
  static const repositoryOwner = 'tesonepdf';
  static const repositoryName = 'dart-pdf';
  static const sourceUrl =
      'https://github.com/$repositoryOwner/$repositoryName';

  /// Where the About box sends feedback.
  static const feedbackIssueUrl = '$sourceUrl/issues/new';

  /// Contact email shown in the About box, for users without a GitHub account.
  static const contactEmail = 'infoesuggerimenti@gmail.com';

  /// [name] as the running build presents it: `DartPDF Nightly` for the
  /// rolling nightly, so it is never mistaken for a stable install.
  static const displayName = kProductDisplayName;

  /// Release channel from `PDF_BUILD_CHANNEL` (`stable` unless CI says
  /// otherwise).
  static const buildChannel = kBuildChannel;
  static const isNightly = kIsNightlyBuild;

  /// Git commit supplied by CI through `--dart-define=PDF_BUILD_COMMIT=...`.
  /// Release builds without the define stay honest rather than inventing one.
  static const buildCommit =
      String.fromEnvironment('PDF_BUILD_COMMIT', defaultValue: 'unknown');

  /// Version and build number exactly as CI wrote them
  /// (`--dart-define=PDF_BUILD_VERSION=6.326.0942`, `PDF_BUILD_NUMBER=494`).
  /// The Windows version resource keeps numbers only and would drop the
  /// leading zero of the time, so when these are set they win over what
  /// [PackageInfo] reports.
  static const _definedVersion = String.fromEnvironment('PDF_BUILD_VERSION');
  static const _definedBuildNumber =
      String.fromEnvironment('PDF_BUILD_NUMBER');

  static String version = '1.4.1';

  /// Build number from the same artifact (`+18` in `2.0.0+18`). Empty when
  /// unavailable. Kept separate from [version] because two builds of one
  /// version are otherwise indistinguishable in a diagnostics export.
  static String buildNumber = '';

  /// The version as shown to the user. Every nightly shares the package
  /// version of the release it is heading towards, so a nightly adds its
  /// source commit to tell one night's build from the next.
  static String get displayVersion => !isNightly && buildNumber.isNotEmpty
      ? '$version#$buildNumber' // identificativo unico VERSIONE#BUILD
      : formatDisplayVersion(
          version: version,
          nightly: isNightly,
          commit: buildCommit,
        );

  /// [displayVersion] for an explicit channel and commit, so both channels
  /// are testable from one compiled build.
  @visibleForTesting
  static String formatDisplayVersion({
    required String version,
    required bool nightly,
    required String commit,
  }) {
    if (!nightly) return version;
    final short = commit.length > 7 ? commit.substring(0, 7) : commit;
    return short.isEmpty || short == 'unknown'
        ? '$version nightly'
        : '$version nightly ($short)';
  }

  /// Populates [version] from the platform package metadata. Best-effort: any
  /// failure leaves the fallback in place.
  static Future<void> load() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) version = info.version;
      buildNumber = info.buildNumber;
    } catch (_) {
      // Keep the fallback; the About box is non-critical.
    }
    if (_definedVersion.isNotEmpty) version = _definedVersion;
    if (_definedBuildNumber.isNotEmpty) buildNumber = _definedBuildNumber;
  }
}
