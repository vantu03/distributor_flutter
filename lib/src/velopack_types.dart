// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

/// Pure-Dart data models for the official Velopack C API.
library;

/// An update package listed by a Velopack release feed.
final class VelopackAsset {
  /// Describes a full or delta update package.
  const VelopackAsset({
    required this.packageId,
    required this.version,
    required this.type,
    required this.fileName,
    required this.sha1,
    required this.sha256,
    required this.size,
    required this.notesMarkdown,
    required this.notesHtml,
  });

  /// The application identifier used by the packager.
  final String packageId;

  /// The version supplied by the release feed.
  final String version;

  /// The Velopack package type, such as Full or Delta.
  final String type;

  /// The package file name in the feed.
  final String fileName;

  /// The SHA-1 digest recorded in the feed.
  final String sha1;

  /// The SHA-256 digest recorded in the feed.
  final String sha256;

  /// The package size in bytes.
  final int size;

  /// Release notes in Markdown.
  final String notesMarkdown;

  /// Release notes in HTML.
  final String notesHtml;

  @override
  bool operator ==(Object other) =>
      other is VelopackAsset &&
      other.packageId == packageId &&
      other.version == version &&
      other.type == type &&
      other.fileName == fileName &&
      other.sha1 == sha1 &&
      other.sha256 == sha256 &&
      other.size == size &&
      other.notesMarkdown == notesMarkdown &&
      other.notesHtml == notesHtml;

  @override
  int get hashCode => Object.hash(
    packageId,
    version,
    type,
    fileName,
    sha1,
    sha256,
    size,
    notesMarkdown,
    notesHtml,
  );
}

/// The release and optional delta chain selected by Velopack.
final class VelopackUpdateInfo {
  /// Creates the information used to download a selected update.
  const VelopackUpdateInfo({
    required this.targetFullRelease,
    this.baseRelease,
    this.deltasToTarget = const [],
    this.isDowngrade = false,
  });

  /// The full release that will be installed.
  final VelopackAsset targetFullRelease;

  /// The starting release for a delta update, when available.
  final VelopackAsset? baseRelease;

  /// The ordered delta packages needed to reach the full release.
  final List<VelopackAsset> deltasToTarget;

  /// Whether the target version is older than the installed version.
  final bool isDowngrade;

  /// The total size of the delta chain or full package in bytes.
  int get estimatedDownloadBytes {
    if (deltasToTarget.isNotEmpty) {
      var total = 0;
      for (final delta in deltasToTarget) {
        total += delta.size;
      }
      if (total > 0) return total;
    }
    return targetFullRelease.size;
  }
}

/// Settings for the Velopack update manager.
final class VelopackUpdateOptions {
  /// Creates update settings with Velopack defaults.
  const VelopackUpdateOptions({
    this.allowVersionDowngrade = false,
    this.explicitChannel,
    this.maximumDeltasBeforeFallback = 10,
  });

  /// Whether the update manager may select an older version.
  final bool allowVersionDowngrade;

  /// The release channel to use instead of the installed channel.
  final String? explicitChannel;

  /// The maximum delta count before a full package is preferred.
  final int maximumDeltasBeforeFallback;
}

/// An explicit installation layout for custom hosts and tests.
final class VelopackLocatorConfig {
  /// Provides paths used in place of automatic installation discovery.
  const VelopackLocatorConfig({
    required this.rootAppDir,
    required this.updateExePath,
    required this.packagesDir,
    required this.manifestPath,
    required this.currentBinaryDir,
    this.isPortable = true,
  });

  /// The root of the installed application.
  final String rootAppDir;

  /// The updater executable to launch when applying an update.
  final String updateExePath;

  /// The directory used for downloaded update packages.
  final String packagesDir;

  /// The path to the installed Velopack manifest.
  final String manifestPath;

  /// The directory containing the current application binary.
  final String currentBinaryDir;

  /// Whether the installation uses Velopack portable mode.
  final bool isPortable;
}

/// A release feed that can be opened by the update manager.
sealed class VelopackUpdateSource {
  /// Initializes the shared part of a release feed.
  const VelopackUpdateSource();

  /// The repository URL, feed URL, or local directory path.
  String get location;

  /// Selects a source by interpreting a URL or local filesystem path.
  factory VelopackUpdateSource.parse(
    String urlOrPath, {
    String? accessToken,
    bool prerelease = false,
  }) {
    final trimmed = urlOrPath.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.toLowerCase() == 'github.com') {
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segments.length == 2) {
        final owner = segments[0];
        final repo = segments[1].endsWith('.git')
            ? segments[1].substring(0, segments[1].length - 4)
            : segments[1];
        return VelopackGitHubSource(
          repoUrl: 'https://github.com/$owner/$repo',
          accessToken: accessToken,
          prerelease: prerelease,
        );
      }
    }
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      return VelopackHttpSource(url: trimmed);
    }
    return VelopackFileSource(path: trimmed);
  }
}

/// A feed backed by GitHub Releases.
final class VelopackGitHubSource extends VelopackUpdateSource {
  /// Opens releases for a GitHub repository.
  const VelopackGitHubSource({
    required this.repoUrl,
    this.accessToken,
    this.prerelease = false,
  });

  /// The GitHub repository URL.
  final String repoUrl;

  /// An optional token supplied by the caller for a private repository.
  final String? accessToken;

  /// Whether GitHub prereleases are eligible for updates.
  final bool prerelease;

  @override
  String get location => repoUrl;
}

/// A feed served from a base HTTP or HTTPS URL.
final class VelopackHttpSource extends VelopackUpdateSource {
  /// Opens a Velopack feed at the provided base URL.
  const VelopackHttpSource({required this.url, this.timeoutMilliseconds = 0});

  /// The base URL containing the feed and update packages.
  final String url;

  /// The request timeout in milliseconds. Zero uses the native default.
  final int timeoutMilliseconds;

  @override
  String get location => url;
}

/// A feed stored in a local filesystem directory.
final class VelopackFileSource extends VelopackUpdateSource {
  /// Opens a local directory containing release files.
  const VelopackFileSource({required this.path});

  /// The directory containing the feed and update packages.
  final String path;

  @override
  String get location => path;
}

/// The result of probing the current application installation.
final class VelopackInstallationStatus {
  const VelopackInstallationStatus._({
    required this.isSupported,
    required this.isInstalled,
    this.appId,
    this.currentVersion,
    this.isPortable = false,
    this.pendingRestartAsset,
    this.unavailableReason,
  });

  /// Reports an installed Velopack application.
  const VelopackInstallationStatus.installed({
    required String appId,
    required String currentVersion,
    required bool isPortable,
    VelopackAsset? pendingRestartAsset,
  }) : this._(
         isSupported: true,
         isInstalled: true,
         appId: appId,
         currentVersion: currentVersion,
         isPortable: isPortable,
         pendingRestartAsset: pendingRestartAsset,
       );

  /// Reports a supported platform without a detected installation.
  const VelopackInstallationStatus.notInstalled({String? reason})
    : this._(isSupported: true, isInstalled: false, unavailableReason: reason);

  /// Reports that the current process cannot use Velopack.
  const VelopackInstallationStatus.unsupported({String? reason})
    : this._(isSupported: false, isInstalled: false, unavailableReason: reason);

  /// Whether native updates are available in this process.
  final bool isSupported;

  /// Whether an installed application was detected.
  final bool isInstalled;

  /// The detected application identifier, when installed.
  final String? appId;

  /// The installed version, when available.
  final String? currentVersion;

  /// Whether the installation uses Velopack portable mode.
  final bool isPortable;

  /// The staged update waiting for the app to exit, if any.
  final VelopackAsset? pendingRestartAsset;

  /// The reason inspection could not find a usable installation.
  final String? unavailableReason;
}

/// The outcome of checking the configured release feed.
enum VelopackUpdateCheckStatus {
  /// The feed offers an update.
  updateAvailable,

  /// The installed version is current for this feed.
  noUpdateAvailable,

  /// The feed has no releases for the selected channel.
  remoteIsEmpty,
}

/// The outcome of a feed check and the selected update, if any.
final class VelopackUpdateCheckResult {
  /// Creates the result of a feed check.
  const VelopackUpdateCheckResult({required this.status, this.updateInfo});

  /// The outcome reported by Velopack.
  final VelopackUpdateCheckStatus status;

  /// Details of the selected update when one is available.
  final VelopackUpdateInfo? updateInfo;
}

/// An error reported when opening or using the native update manager.
class VelopackException implements Exception {
  /// Creates an error with a diagnostic message.
  const VelopackException(this.message, {this.isLibraryUnavailable = false});

  /// A human-readable diagnostic message.
  final String message;

  /// Whether the native updater is unavailable in this process.
  final bool isLibraryUnavailable;

  @override
  String toString() => 'VelopackException: $message';
}
