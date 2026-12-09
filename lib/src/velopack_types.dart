// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

/// Pure-Dart data models for the official Velopack C API.
library;

import 'dart:async';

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

  /// The Velopack package type, such as `Full` or `Delta`.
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

  @override
  String toString() =>
      'VelopackAsset(packageId: $packageId, version: $version, '
      'type: $type, fileName: $fileName, size: $size)';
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

  @override
  String toString() =>
      'VelopackUpdateInfo(target: ${targetFullRelease.version}, '
      'deltas: ${deltasToTarget.length}, isDowngrade: $isDowngrade)';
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
  ///
  /// The default is `10`. Pass a negative value (such as `-1`) to disable
  /// delta updates and always download full packages.
  final int maximumDeltasBeforeFallback;

  /// Returns a copy of these options with the given fields replaced.
  VelopackUpdateOptions copyWith({
    bool? allowVersionDowngrade,
    String? explicitChannel,
    bool clearExplicitChannel = false,
    int? maximumDeltasBeforeFallback,
  }) {
    return VelopackUpdateOptions(
      allowVersionDowngrade:
          allowVersionDowngrade ?? this.allowVersionDowngrade,
      explicitChannel: clearExplicitChannel
          ? null
          : (explicitChannel ?? this.explicitChannel),
      maximumDeltasBeforeFallback:
          maximumDeltasBeforeFallback ?? this.maximumDeltasBeforeFallback,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is VelopackUpdateOptions &&
      other.allowVersionDowngrade == allowVersionDowngrade &&
      other.explicitChannel == explicitChannel &&
      other.maximumDeltasBeforeFallback == maximumDeltasBeforeFallback;

  @override
  int get hashCode => Object.hash(
    allowVersionDowngrade,
    explicitChannel,
    maximumDeltasBeforeFallback,
  );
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

/// A streamed package payload returned by a [VelopackCustomSource].
final class VelopackAssetDownload {
  /// Creates a download response for a Velopack package asset.
  const VelopackAssetDownload({required this.stream, this.contentLength});

  /// The byte stream of the `.nupkg` package.
  final Stream<List<int>> stream;

  /// The total byte length of [stream], when known.
  ///
  /// Supplying [contentLength] allows Velopack to report accurate download
  /// progress from `0` to `100`.
  final int? contentLength;
}

/// A release feed that can be opened by the update manager.
sealed class VelopackUpdateSource {
  /// Initializes the shared part of a release feed.
  const VelopackUpdateSource();

  /// The repository URL, feed URL, local directory path, or source label.
  String get location;

  /// Selects a source by interpreting a URL or local filesystem path.
  ///
  /// Recognizes:
  /// - `https://github.com/<owner>/<repo>` as [VelopackGitHubSource]
  /// - `https://gitlab.com/api/v4/projects/...` and
  ///   `https://gitlab.com/<group>/<project>` as [VelopackGitLabSource]
  /// - `https://gitea.com/<owner>/<repo>` as [VelopackGiteaSource]
  /// - Other `http://` and `https://` URLs as [VelopackHttpSource]
  /// - All other strings as [VelopackFileSource]
  factory VelopackUpdateSource.parse(
    String urlOrPath, {
    String? accessToken,
    bool prerelease = false,
    Map<String, String> headers = const {},
    int timeoutMilliseconds = 0,
  }) {
    final trimmed = urlOrPath.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      final host = uri.host.toLowerCase();
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();

      if (host == 'github.com' && segments.length == 2) {
        final owner = segments[0];
        final repo = _stripDotGit(segments[1]);
        return VelopackGitHubSource(
          repoUrl: 'https://github.com/$owner/$repo',
          accessToken: accessToken,
          prerelease: prerelease,
        );
      }

      if (host == 'gitlab.com') {
        if (segments.length >= 4 &&
            segments[0] == 'api' &&
            segments[1] == 'v4' &&
            segments[2] == 'projects') {
          return VelopackGitLabSource(
            repoUrl: _stripTrailingSlashes(trimmed),
            accessToken: accessToken,
            prerelease: prerelease,
          );
        }
        if (segments.length >= 2 &&
            !segments.contains('-') &&
            segments.first != 'api') {
          final normalized = [
            ...segments.sublist(0, segments.length - 1),
            _stripDotGit(segments.last),
          ].join('/');
          return VelopackGitLabSource.project(
            projectPathOrId: normalized,
            accessToken: accessToken,
            prerelease: prerelease,
          );
        }
      }

      if (host == 'gitea.com' && segments.length == 2) {
        final owner = segments[0];
        final repo = _stripDotGit(segments[1]);
        return VelopackGiteaSource(
          repoUrl: 'https://gitea.com/$owner/$repo',
          accessToken: accessToken,
          prerelease: prerelease,
        );
      }

      return VelopackHttpSource(
        url: trimmed,
        headers: headers,
        timeoutMilliseconds: timeoutMilliseconds,
      );
    }
    return VelopackFileSource(path: trimmed);
  }
}

String _stripDotGit(String segment) => segment.endsWith('.git')
    ? segment.substring(0, segment.length - 4)
    : segment;

String _stripTrailingSlashes(String value) {
  var end = value.length;
  while (end > 0 && value.codeUnitAt(end - 1) == 0x2F) {
    end--;
  }
  return value.substring(0, end);
}

/// A feed backed by GitHub or GitHub Enterprise Releases.
final class VelopackGitHubSource extends VelopackUpdateSource {
  /// Opens releases for a GitHub repository.
  const VelopackGitHubSource({
    required this.repoUrl,
    this.accessToken,
    this.prerelease = false,
  });

  /// The GitHub repository URL (for example `https://github.com/owner/repo`).
  final String repoUrl;

  /// An optional token supplied by the caller for a private repository.
  final String? accessToken;

  /// Whether GitHub prereleases are eligible for updates.
  final bool prerelease;

  @override
  String get location => repoUrl;
}

/// A feed backed by GitLab Releases.
///
/// Velopack's GitLab source expects the GitLab v4 project API endpoint (for
/// example `https://gitlab.com/api/v4/projects/<id-or-encoded-path>`). Use
/// [VelopackGitLabSource.project] to construct that endpoint from a project ID
/// or `group/project` path.
final class VelopackGitLabSource extends VelopackUpdateSource {
  /// Opens releases for a GitLab project API URL.
  const VelopackGitLabSource({
    required this.repoUrl,
    this.accessToken,
    this.prerelease = false,
  });

  /// Constructs a GitLab source from a numeric project ID or `group/project`
  /// path on [baseUrl] (defaulting to `https://gitlab.com`).
  factory VelopackGitLabSource.project({
    required String projectPathOrId,
    String baseUrl = 'https://gitlab.com',
    String? accessToken,
    bool prerelease = false,
  }) {
    final cleanBase = _stripTrailingSlashes(baseUrl.trim());
    final cleanPath = _stripDotGit(
      projectPathOrId.trim().replaceAll(RegExp(r'^/+|/+$'), ''),
    );
    final encoded = Uri.encodeComponent(cleanPath);
    return VelopackGitLabSource(
      repoUrl: '$cleanBase/api/v4/projects/$encoded',
      accessToken: accessToken,
      prerelease: prerelease,
    );
  }

  /// The GitLab project API URL.
  final String repoUrl;

  /// An optional GitLab personal or deploy token sent via `PRIVATE-TOKEN`.
  final String? accessToken;

  /// Whether GitLab upcoming releases are eligible for updates.
  final bool prerelease;

  @override
  String get location => repoUrl;
}

/// A feed backed by Gitea Releases.
final class VelopackGiteaSource extends VelopackUpdateSource {
  /// Opens releases for a Gitea repository.
  const VelopackGiteaSource({
    required this.repoUrl,
    this.accessToken,
    this.prerelease = false,
  });

  /// The Gitea repository URL (for example `https://gitea.example.com/owner/repo`).
  final String repoUrl;

  /// An optional Gitea token sent via `Authorization: token <accessToken>`.
  final String? accessToken;

  /// Whether Gitea prereleases are eligible for updates.
  final bool prerelease;

  @override
  String get location => repoUrl;
}

/// A feed backed by the hosted Velopack Flow service (`https://velopack.io`).
final class VelopackFlowSource extends VelopackUpdateSource {
  /// Creates a Velopack Flow source, optionally overriding [baseUri].
  const VelopackFlowSource({this.baseUri});

  /// Optional base URI for the Velopack Flow API.
  ///
  /// When `null`, Velopack uses `https://api.velopack.io/`.
  final String? baseUri;

  @override
  String get location => baseUri ?? 'https://api.velopack.io/';
}

/// A feed served from a base HTTP or HTTPS URL.
final class VelopackHttpSource extends VelopackUpdateSource {
  /// Opens a Velopack feed at the provided base URL.
  const VelopackHttpSource({
    required this.url,
    this.headers = const {},
    this.timeoutMilliseconds = 0,
  });

  /// Opens a Velopack HTTP feed authenticated with a `Bearer` token.
  factory VelopackHttpSource.bearer({
    required String url,
    required String token,
    Map<String, String> headers = const {},
    int timeoutMilliseconds = 0,
  }) {
    return VelopackHttpSource(
      url: url,
      headers: Map<String, String>.unmodifiable({
        ...headers,
        'Authorization': 'Bearer $token',
      }),
      timeoutMilliseconds: timeoutMilliseconds,
    );
  }

  /// The base URL containing the feed and update packages.
  final String url;

  /// Additional HTTP headers sent with feed and package requests.
  final Map<String, String> headers;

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

/// An asynchronous custom update source powered by Dart callbacks.
///
/// Callbacks run safely on the caller's Dart isolate and are bridged to
/// Velopack through an ephemeral authenticated loopback server, avoiding
/// cross-thread native callback hazards while keeping Velopack's native
/// SemVer matching, delta resolution, checksum verification, and real-time
/// progress reporting.
final class VelopackCustomSource extends VelopackUpdateSource {
  /// Creates a custom update source backed by [fetchReleaseFeed] and
  /// [downloadAsset].
  const VelopackCustomSource({
    required this.fetchReleaseFeed,
    required this.downloadAsset,
    this.description = 'custom',
    this.timeoutMilliseconds = 0,
  });

  /// Fetches the raw Velopack release feed JSON (for example the contents of
  /// `releases.<channel>.json`) for the requested `releasesFileName`.
  final Future<String> Function(String releasesFileName) fetchReleaseFeed;

  /// Streams the bytes for the requested `asset` when Velopack downloads a
  /// delta or full update package.
  final Future<VelopackAssetDownload> Function(VelopackAsset asset)
  downloadAsset;

  /// Human-readable description returned by [location].
  final String description;

  /// Optional HTTP timeout in milliseconds applied to loopback transfers.
  final int timeoutMilliseconds;

  @override
  String get location => description;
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

  /// Whether an update is available and [updateInfo] is populated.
  bool get hasUpdate =>
      status == VelopackUpdateCheckStatus.updateAvailable && updateInfo != null;
}

/// Severity level for diagnostic log entries.
enum VelopackLogLevel {
  /// Detailed internal tracing from Velopack.
  trace,

  /// Debug-level diagnostics.
  debug,

  /// General operational information.
  info,

  /// Recoverable warning.
  warn,

  /// Error reported by Velopack or the Dart client.
  error;

  /// Parses a level string emitted by `velopack_libc`.
  static VelopackLogLevel parse(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'trace' => VelopackLogLevel.trace,
      'debug' => VelopackLogLevel.debug,
      'info' => VelopackLogLevel.info,
      'warn' || 'warning' => VelopackLogLevel.warn,
      'error' => VelopackLogLevel.error,
      _ => VelopackLogLevel.info,
    };
  }
}

/// Origin of a [VelopackLogEntry].
enum VelopackLogSource {
  /// Emitted by the native `velopack_libc` library.
  native,

  /// Emitted by the Dart client wrapper.
  client,
}

/// A diagnostic log message emitted by Velopack or `distributor_flutter`.
final class VelopackLogEntry {
  /// Creates a diagnostic log entry.
  const VelopackLogEntry({
    required this.level,
    required this.message,
    required this.timestamp,
    required this.source,
  });

  /// Severity level of the message.
  final VelopackLogLevel level;

  /// Human-readable log message.
  final String message;

  /// Local time when the entry was recorded in Dart.
  final DateTime timestamp;

  /// Whether this entry originated in `velopack_libc` or the Dart wrapper.
  final VelopackLogSource source;

  @override
  String toString() => '[${level.name.toUpperCase()}][${source.name}] $message';
}

/// Lifecycle facts captured when the Velopack startup hook ran.
final class VelopackStartupEvents {
  /// Creates a snapshot of Velopack startup lifecycle state.
  const VelopackStartupEvents({
    this.didAutoHookRun = false,
    this.isFirstRun = false,
    this.firstRunVersion,
    this.isRestartedAfterUpdate = false,
    this.restartedVersion,
    this.wasAutoApplyDisabled = false,
  });

  /// Whether the native pre-GUI plugin startup hook executed before `main()`.
  final bool didAutoHookRun;

  /// Whether Velopack launched this process for its first run after install.
  final bool isFirstRun;

  /// The application version reported with the first-run event, if any.
  final String? firstRunVersion;

  /// Whether Velopack restarted this process right after applying an update.
  final bool isRestartedAfterUpdate;

  /// The application version reported with the post-update restart event, if any.
  final String? restartedVersion;

  /// Whether automatic update application on startup was disabled.
  final bool wasAutoApplyDisabled;

  @override
  bool operator ==(Object other) =>
      other is VelopackStartupEvents &&
      other.didAutoHookRun == didAutoHookRun &&
      other.isFirstRun == isFirstRun &&
      other.firstRunVersion == firstRunVersion &&
      other.isRestartedAfterUpdate == isRestartedAfterUpdate &&
      other.restartedVersion == restartedVersion &&
      other.wasAutoApplyDisabled == wasAutoApplyDisabled;

  @override
  int get hashCode => Object.hash(
    didAutoHookRun,
    isFirstRun,
    firstRunVersion,
    isRestartedAfterUpdate,
    restartedVersion,
    wasAutoApplyDisabled,
  );

  @override
  String toString() =>
      'VelopackStartupEvents(autoHook: $didAutoHookRun, '
      'firstRun: $isFirstRun${firstRunVersion != null ? ' ($firstRunVersion)' : ''}, '
      'restarted: $isRestartedAfterUpdate${restartedVersion != null ? ' ($restartedVersion)' : ''}, '
      'autoApplyDisabled: $wasAutoApplyDisabled)';
}

/// Configuration for manually running the Velopack startup hook from Dart.
///
/// Use this when automatic pre-GUI startup execution is disabled with
/// `VELOPACK_DISABLE_AUTO_HOOK`, or inside non-Flutter Dart hosts and tests.
final class VelopackAppOptions {
  /// Creates options for [VelopackApp.run] / [runVelopackAppHook].
  const VelopackAppOptions({
    this.autoApplyOnStartup,
    this.args,
    this.locator,
    this.onFirstRun,
    this.onRestarted,
  });

  /// Whether Velopack should automatically apply a downloaded update on
  /// startup (`true` by default in Velopack).
  final bool? autoApplyOnStartup;

  /// Optional CLI arguments overriding `Platform.executableArguments` /
  /// process arguments for Velopack startup handling.
  final List<String>? args;

  /// Optional explicit locator used during startup handling (useful in tests).
  final VelopackLocatorConfig? locator;

  /// Synchronously invoked on the calling isolate if Velopack detects first
  /// run after installation.
  final void Function(String version)? onFirstRun;

  /// Synchronously invoked on the calling isolate if Velopack detects that the
  /// app was restarted after applying an update.
  final void Function(String version)? onRestarted;
}

/// An error reported when opening or using the native update manager.
class VelopackException implements Exception {
  /// Creates an error with a diagnostic message.
  const VelopackException(
    this.message, {
    this.isLibraryUnavailable = false,
    this.isOperationInProgress = false,
  });

  /// A human-readable diagnostic message.
  final String message;

  /// Whether the native updater is unavailable in this process.
  final bool isLibraryUnavailable;

  /// Whether the failure occurred because another download is already active.
  final bool isOperationInProgress;

  @override
  String toString() => 'VelopackException: $message';
}
