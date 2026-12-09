// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

/// Cross-platform distribution models for Desktop, App Store, Google Play, and
/// external download URLs.
library;

import 'dart:async';

import 'velopack_types.dart';

/// Parsed semantic version used to compare installed and available releases.
final class AppVersion implements Comparable<AppVersion> {
  /// Creates a semantic version instance.
  const AppVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease = const [],
    this.buildMetadata,
  });

  /// Major version number.
  final int major;

  /// Minor version number.
  final int minor;

  /// Patch version number.
  final int patch;

  /// Dot-separated pre-release identifiers (for example `['beta', '1']`).
  final List<String> preRelease;

  /// Optional build metadata after `+` (ignored for precedence per SemVer 2.0).
  final String? buildMetadata;

  /// Whether this version has pre-release identifiers.
  bool get isPreRelease => preRelease.isNotEmpty;

  /// Parses [raw] into an [AppVersion], throwing [FormatException] if invalid.
  ///
  /// Accepts optional leading `v`/`V`, two-segment versions (for example `1.2`
  /// as `1.2.0`), pre-release suffixes (`-beta.1`), and build metadata (`+42`).
  factory AppVersion.parse(String raw) {
    final parsed = tryParse(raw);
    if (parsed == null) {
      throw FormatException('Invalid semantic version: "$raw"');
    }
    return parsed;
  }

  /// Attempts to parse [raw] into an [AppVersion], returning `null` on failure.
  static AppVersion? tryParse(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
      trimmed = trimmed.substring(1);
    }

    String? build;
    final plusIndex = trimmed.indexOf('+');
    if (plusIndex != -1) {
      build = trimmed.substring(plusIndex + 1);
      if (build.isEmpty) return null;
      trimmed = trimmed.substring(0, plusIndex);
    }

    var preRelease = const <String>[];
    final dashIndex = trimmed.indexOf('-');
    if (dashIndex != -1) {
      final preRaw = trimmed.substring(dashIndex + 1);
      if (preRaw.isEmpty) return null;
      preRelease = preRaw.split('.');
      if (preRelease.any((part) => part.isEmpty)) return null;
      trimmed = trimmed.substring(0, dashIndex);
    }

    final core = trimmed.split('.');
    if (core.length < 2 || core.length > 3) return null;
    final major = int.tryParse(core[0]);
    final minor = int.tryParse(core[1]);
    final patch = core.length == 3 ? int.tryParse(core[2]) : 0;
    if (major == null ||
        minor == null ||
        patch == null ||
        major < 0 ||
        minor < 0 ||
        patch < 0) {
      return null;
    }

    return AppVersion(
      major: major,
      minor: minor,
      patch: patch,
      preRelease: List<String>.unmodifiable(preRelease),
      buildMetadata: build,
    );
  }

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);

    if (preRelease.isEmpty && other.preRelease.isEmpty) return 0;
    if (preRelease.isEmpty) return 1; // Stable > pre-release.
    if (other.preRelease.isEmpty) return -1;

    final minLen = preRelease.length < other.preRelease.length
        ? preRelease.length
        : other.preRelease.length;
    for (var i = 0; i < minLen; i++) {
      final a = preRelease[i];
      final b = other.preRelease[i];
      if (a == b) continue;
      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) {
        return aNum.compareTo(bNum);
      }
      if (aNum != null) return -1; // Numeric < non-numeric per SemVer 2.0.
      if (bNum != null) return 1;
      return a.compareTo(b);
    }
    return preRelease.length.compareTo(other.preRelease.length);
  }

  /// Whether this version has higher precedence than [other].
  bool operator >(AppVersion other) => compareTo(other) > 0;

  /// Whether this version has higher or equal precedence to [other].
  bool operator >=(AppVersion other) => compareTo(other) >= 0;

  /// Whether this version has lower precedence than [other].
  bool operator <(AppVersion other) => compareTo(other) < 0;

  /// Whether this version has lower or equal precedence to [other].
  bool operator <=(AppVersion other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, Object.hashAll(preRelease));

  @override
  String toString() {
    final buffer = StringBuffer('$major.$minor.$patch');
    if (preRelease.isNotEmpty) {
      buffer.write('-${preRelease.join('.')}');
    }
    if (buildMetadata != null) {
      buffer.write('+$buildMetadata');
    }
    return buffer.toString();
  }
}

/// Target platform recognized by [AppDistributor].
enum AppDistributionPlatform {
  /// Microsoft Windows desktop.
  windows,

  /// Apple macOS desktop.
  macos,

  /// Linux desktop.
  linux,

  /// Apple iOS / iPadOS.
  ios,

  /// Android.
  android,

  /// Web browser runtime.
  web,

  /// Any other unsupported platform.
  other,
}

/// Distribution backend selected for a platform check.
enum AppDistributionChannelType {
  /// Desktop in-app auto-updater powered by Velopack.
  velopack,

  /// Apple App Store listing and iTunes Lookup API.
  appStore,

  /// Google Play Store listing and optional manifest/resolver.
  googlePlay,

  /// Direct external download URL or JSON release manifest.
  externalUrl,

  /// No update source configured for this platform.
  none,
}

/// Outcome of a cross-platform update check.
enum AppUpdateCheckStatus {
  /// A newer release is available.
  updateAvailable,

  /// The current version is up to date.
  noUpdateAvailable,

  /// The remote feed or store lookup returned no releases.
  remoteIsEmpty,

  /// Update checking is unavailable or unconfigured on this platform.
  unavailable,
}

/// How an available update should be delivered to the user.
enum AppUpdateDeliveryMode {
  /// Download and install inside the desktop app via `VelopackClient`.
  inAppVelopack,

  /// Redirect the user to an app store listing (App Store or Google Play).
  storeRedirect,

  /// Open an external browser/download URL.
  externalDownload,

  /// No delivery action available.
  none,
}

/// Lightweight HTTP response returned by an [AppHttpGetter].
final class AppHttpResponse {
  /// Creates an HTTP response snapshot.
  const AppHttpResponse({required this.statusCode, required this.body});

  /// HTTP status code (for example `200`).
  final int statusCode;

  /// Decoded UTF-8 response body.
  final String body;
}

/// Pluggable HTTP `GET` callback for custom transports, Web, and tests.
typedef AppHttpGetter = Future<AppHttpResponse> Function(
  Uri uri,
  Map<String, String> headers,
  Duration? timeout,
);

/// Pluggable external URL opener (for example `launchUrl` from `url_launcher`).
typedef AppUrlOpener = FutureOr<bool> Function(Uri uri);

/// Release metadata resolved from an App Store, Google Play manifest, or
/// external release feed.
final class AppReleaseMetadata {
  /// Creates release metadata for a store or external update source.
  const AppReleaseMetadata({
    required this.version,
    this.downloadUrl,
    this.releaseNotes,
    this.isMandatory = false,
    this.minimumOsVersion,
    this.sha256,
    this.publishedAt,
  });

  /// Latest version string (SemVer).
  final String version;

  /// Optional download or store listing URL overriding the source default.
  final Uri? downloadUrl;

  /// Release notes text (Markdown or plain text).
  final String? releaseNotes;

  /// Whether the release is marked as mandatory/forced by the publisher.
  final bool isMandatory;

  /// Optional minimum OS version declared by the store or manifest.
  final String? minimumOsVersion;

  /// Optional SHA-256 digest declared by an external release manifest.
  final String? sha256;

  /// Optional publication timestamp when provided by the store or manifest.
  final DateTime? publishedAt;
}

/// A cross-platform release source for Mobile stores and External URLs.
sealed class AppDistributionSource {
  /// Creates a distribution source.
  const AppDistributionSource();
}

/// Apple App Store update source backed by the official iTunes Lookup API.
final class AppStoreSource extends AppDistributionSource {
  /// Creates an App Store source identified by [bundleId], [appId], or both.
  ///
  /// Supply [countryCode] (ISO 3166-1 alpha-2, such as `'us'` or `'vn'`) when
  /// your app is only published in specific storefronts.
  const AppStoreSource({
    this.bundleId,
    this.appId,
    this.countryCode,
    this.lookupBaseUri,
    this.timeoutMilliseconds = 15000,
  }) : assert(
         bundleId != null || appId != null,
         'AppStoreSource requires bundleId or appId.',
       );

  /// Reverse-DNS bundle identifier (for example `com.example.app`).
  final String? bundleId;

  /// Numeric Apple App Store track ID (for example `1234567890`).
  final String? appId;

  /// Optional two-letter storefront country code (for example `'us'`).
  final String? countryCode;

  /// Optional override for the iTunes Lookup base URI (useful for proxies or
  /// unit tests; defaults to `https://itunes.apple.com/lookup`).
  final String? lookupBaseUri;

  /// Request timeout in milliseconds. Zero disables the timeout.
  final int timeoutMilliseconds;

  /// Canonical App Store web URL when [appId] is known, or `null` until
  /// resolved by the lookup API.
  Uri? get storeUri {
    final id = appId?.trim();
    if (id == null || id.isEmpty) return null;
    final cleanId = id.startsWith('id') ? id : 'id$id';
    final country = countryCode?.trim().toLowerCase();
    if (country != null && country.isNotEmpty) {
      return Uri.parse('https://apps.apple.com/$country/app/$cleanId');
    }
    return Uri.parse('https://apps.apple.com/app/$cleanId');
  }

  /// Builds the iTunes Lookup API request URI.
  Uri buildLookupUri() {
    final base = Uri.parse(
      (lookupBaseUri?.trim().isNotEmpty ?? false)
          ? lookupBaseUri!.trim()
          : 'https://itunes.apple.com/lookup',
    );
    final query = <String, String>{...base.queryParameters};
    if (appId != null && appId!.trim().isNotEmpty) {
      final rawId = appId!.trim();
      query['id'] = rawId.startsWith('id') ? rawId.substring(2) : rawId;
    } else if (bundleId != null && bundleId!.trim().isNotEmpty) {
      query['bundleId'] = bundleId!.trim();
    }
    if (countryCode != null && countryCode!.trim().isNotEmpty) {
      query['country'] = countryCode!.trim().toLowerCase();
    }
    return base.replace(queryParameters: query);
  }
}

/// Google Play Store update source for Android applications.
///
/// Generates canonical `https://play.google.com/...` and `market://...` URIs.
/// Because Google Play does not provide an official unauthenticated public JSON
/// version lookup API, supply either [manifestUrl] (a lightweight JSON release
/// manifest hosted on your infrastructure) or [releaseResolver] (for example
/// backed by Firebase Remote Config or your backend) to enable version checks.
final class GooglePlaySource extends AppDistributionSource {
  /// Creates a Google Play source for [packageName].
  const GooglePlaySource({
    required this.packageName,
    this.countryCode,
    this.languageCode,
    this.manifestUrl,
    this.headers = const {},
    this.timeoutMilliseconds = 15000,
    this.releaseResolver,
  });

  /// Android application ID (for example `com.example.app`).
  final String packageName;

  /// Optional storefront country code (`gl` query parameter).
  final String? countryCode;

  /// Optional display language code (`hl` query parameter).
  final String? languageCode;

  /// Optional JSON release manifest URL used to resolve the latest Android
  /// version reliably without scraping Google Play HTML.
  final String? manifestUrl;

  /// Optional HTTP headers sent when requesting [manifestUrl].
  final Map<String, String> headers;

  /// Request timeout in milliseconds for [manifestUrl].
  final int timeoutMilliseconds;

  /// Optional async callback resolving the latest Play Store release metadata.
  final Future<AppReleaseMetadata?> Function()? releaseResolver;

  /// Canonical HTTPS Google Play Store listing URI.
  Uri get storeUri {
    final params = <String, String>{'id': packageName.trim()};
    if (countryCode != null && countryCode!.trim().isNotEmpty) {
      params['gl'] = countryCode!.trim().toUpperCase();
    }
    if (languageCode != null && languageCode!.trim().isNotEmpty) {
      params['hl'] = languageCode!.trim();
    }
    return Uri.https('play.google.com', '/store/apps/details', params);
  }

  /// Native Android `market://` deep link for opening Google Play directly.
  Uri get marketUri => Uri(
    scheme: 'market',
    host: 'details',
    queryParameters: {'id': packageName.trim()},
  );
}

/// External download or website release source usable on any platform.
///
/// Supports:
/// - A hosted JSON release manifest at [manifestUrl] (either flat JSON or
///   platform-keyed under `"platforms": {"linux": {...}, "android": {...}}`).
/// - A custom async [releaseResolver] callback.
/// - Static handoff directly to [downloadUrl] when neither is provided.
final class ExternalUrlSource extends AppDistributionSource {
  /// Creates an external URL distribution source.
  const ExternalUrlSource({
    required this.downloadUrl,
    this.manifestUrl,
    this.headers = const {},
    this.timeoutMilliseconds = 15000,
    this.releaseResolver,
  });

  /// Default download or releases web page URL.
  final String downloadUrl;

  /// Optional JSON release manifest URL checked to determine whether a newer
  /// version is available.
  final String? manifestUrl;

  /// Optional HTTP headers sent when requesting [manifestUrl].
  final Map<String, String> headers;

  /// Request timeout in milliseconds for [manifestUrl].
  final int timeoutMilliseconds;

  /// Optional async callback resolving the latest release metadata.
  final Future<AppReleaseMetadata?> Function()? releaseResolver;

  /// Parsed [downloadUrl] URI.
  Uri get downloadUri => Uri.parse(downloadUrl.trim());
}

/// Unified result returned by [AppDistributor.checkForUpdates].
final class AppUpdateCheckResult {
  /// Creates a unified update check result.
  const AppUpdateCheckResult({
    required this.status,
    required this.channelType,
    required this.deliveryMode,
    this.currentVersion,
    this.latestVersion,
    this.releaseNotes,
    this.isMandatory = false,
    this.isDowngrade = false,
    this.actionUrl,
    this.marketUrl,
    this.velopackUpdate,
    this.unavailableReason,
  });

  /// Outcome of the update check.
  final AppUpdateCheckStatus status;

  /// Which distribution channel handled the check.
  final AppDistributionChannelType channelType;

  /// How the update should be installed or handed off.
  final AppUpdateDeliveryMode deliveryMode;

  /// Installed application version, when known.
  final String? currentVersion;

  /// Target release version, when an update or remote release was resolved.
  final String? latestVersion;

  /// Release notes text, when available.
  final String? releaseNotes;

  /// Whether the remote manifest marked this update as mandatory.
  final bool isMandatory;

  /// Whether the selected update moves to an older version (for example when
  /// switching Velopack channels with downgrade enabled).
  final bool isDowngrade;

  /// Store listing or external download URL to open for non-Velopack updates.
  final Uri? actionUrl;

  /// Optional `market://` URI on Android Google Play.
  final Uri? marketUrl;

  /// Desktop Velopack update payload ready for `VelopackClient.downloadUpdates`
  /// or `downloadUpdatesStream` when [deliveryMode] is
  /// [AppUpdateDeliveryMode.inAppVelopack].
  final VelopackUpdateInfo? velopackUpdate;

  /// Diagnostic reason when [status] is [AppUpdateCheckStatus.unavailable].
  final String? unavailableReason;

  /// Whether a newer (or eligible) release is ready to download or open.
  bool get hasUpdate => status == AppUpdateCheckStatus.updateAvailable;
}
