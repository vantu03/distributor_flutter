// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'distribution_platform_stub.dart'
    if (dart.library.io) 'distribution_platform_io.dart'
    as platform_ops;
import 'distribution_types.dart';
import 'velopack_stub.dart' if (dart.library.io) 'velopack_native.dart';
import 'velopack_types.dart';

const _allowedLaunchSchemes = {'http', 'https', 'market', 'itms-apps'};

/// Pure-Dart plugin registrant used by Flutter on Android and iOS.
///
/// Desktop platforms (Linux, macOS, Windows) register native startup hooks
/// instead; mobile platforms use [AppDistributor] with [AppStoreSource],
/// [GooglePlaySource], and [ExternalUrlSource] without requiring native mobile
/// build toolchains.
final class DistributorFlutterDartPlugin {
  DistributorFlutterDartPlugin._();

  /// Called automatically by Flutter's generated Dart plugin registrant.
  static void registerWith() {}
}

/// Unified cross-platform app update coordinator supporting Desktop Velopack,
/// Apple App Store, Google Play Store, and external download URLs.
///
/// On desktop (Windows, macOS, Linux), prefers in-app updates through
/// [desktop] (`VelopackClient`) when running inside a Velopack installation,
/// and optionally falls back to [fallback] (for example a website download
/// page or Mac App Store listing) when not installed via Velopack.
///
/// On iOS, Android, and Web, resolves updates through [ios], [android], [web],
/// or [fallback] and returns a store or external URL action.
class AppDistributor {
  /// Creates a cross-platform distributor facade.
  const AppDistributor({
    this.currentVersion,
    this.desktop,
    this.ios,
    this.android,
    this.web,
    this.fallback,
    this.allowDesktopFallback = true,
    this.urlOpener,
    this.httpGet,
    this.platformOverride,
  });

  /// Installed application version used for App Store, Google Play, and
  /// external manifest comparisons (and as fallback when Velopack is not
  /// active on desktop).
  final String? currentVersion;

  /// Desktop Velopack client used on Windows, macOS, and Linux.
  final VelopackClient? desktop;

  /// Update source for Apple iOS / iPadOS (typically [AppStoreSource]).
  final AppDistributionSource? ios;

  /// Update source for Android (typically [GooglePlaySource] or
  /// [ExternalUrlSource]).
  final AppDistributionSource? android;

  /// Update source for Web builds (typically [ExternalUrlSource]).
  final AppDistributionSource? web;

  /// Fallback source used when a platform-specific source is absent or when
  /// desktop is running outside a Velopack bundle and [allowDesktopFallback]
  /// is `true`.
  final AppDistributionSource? fallback;

  /// Whether desktop builds running outside a Velopack package should fall
  /// back to [fallback]. Defaults to `true`.
  final bool allowDesktopFallback;

  /// Optional custom URL launcher (for example `url_launcher`'s `launchUrl`).
  ///
  /// Recommended on iOS, Android, and Web; on desktop, falls back to the
  /// native OS launcher when omitted.
  final AppUrlOpener? urlOpener;

  /// Optional custom HTTP GET transport for App Store and JSON manifest
  /// checks (useful for Web, custom TLS/proxies, and deterministic tests).
  final AppHttpGetter? httpGet;

  /// Optional platform override for testing cross-platform routing.
  final AppDistributionPlatform? platformOverride;

  /// Returns the effective target platform for this distributor.
  AppDistributionPlatform get platform =>
      platformOverride ?? platform_ops.currentDistributionPlatform();

  /// Checks for updates using the strategy configured for [platform].
  Future<AppUpdateCheckResult> checkForUpdates({
    VelopackUpdateOptions? desktopOptions,
  }) async {
    final target = platform;
    switch (target) {
      case AppDistributionPlatform.windows:
      case AppDistributionPlatform.macos:
      case AppDistributionPlatform.linux:
        return _checkDesktop(target, desktopOptions: desktopOptions);
      case AppDistributionPlatform.ios:
        final source = ios ?? fallback;
        if (source == null) {
          return _unconfigured(target);
        }
        return _checkDistributionSource(source, target);
      case AppDistributionPlatform.android:
        final source = android ?? fallback;
        if (source == null) {
          return _unconfigured(target);
        }
        return _checkDistributionSource(source, target);
      case AppDistributionPlatform.web:
        final source = web ?? fallback;
        if (source == null) {
          return _unconfigured(target);
        }
        return _checkDistributionSource(source, target);
      case AppDistributionPlatform.other:
        if (fallback != null) {
          return _checkDistributionSource(fallback!, target);
        }
        return _unconfigured(target);
    }
  }

  /// Opens the store or external download URL carried by [result].
  ///
  /// On Android Google Play results, tries [AppUpdateCheckResult.marketUrl]
  /// first when [preferMarketUri] is `true`, falling back to
  /// [AppUpdateCheckResult.actionUrl] if the `market://` handler returns
  /// `false`.
  Future<bool> openUpdateAction(
    AppUpdateCheckResult result, {
    bool preferMarketUri = true,
  }) async {
    if (preferMarketUri && result.marketUrl != null) {
      final openedMarket = await openUrl(result.marketUrl!);
      if (openedMarket) return true;
    }
    if (result.actionUrl != null) {
      return openUrl(result.actionUrl!);
    }
    return false;
  }

  /// Opens [uri] safely using [urlOpener] if supplied, or the desktop OS
  /// fallback launcher otherwise.
  Future<bool> openUrl(Uri uri) async {
    if (!_allowedLaunchSchemes.contains(uri.scheme.toLowerCase())) {
      throw VelopackException(
        'Refusing to open URL with unsupported scheme "${uri.scheme}".',
      );
    }
    if (urlOpener != null) {
      return await urlOpener!(uri);
    }
    return platform_ops.defaultOpenExternalUrl(uri);
  }

  Future<AppUpdateCheckResult> _checkDesktop(
    AppDistributionPlatform target, {
    VelopackUpdateOptions? desktopOptions,
  }) async {
    if (desktop != null) {
      final status = await desktop!.inspect(options: desktopOptions);
      if (status.isInstalled) {
        final check = await desktop!.checkForUpdates(options: desktopOptions);
        switch (check.status) {
          case VelopackUpdateCheckStatus.updateAvailable:
            final info = check.updateInfo!;
            return AppUpdateCheckResult(
              status: AppUpdateCheckStatus.updateAvailable,
              channelType: AppDistributionChannelType.velopack,
              deliveryMode: AppUpdateDeliveryMode.inAppVelopack,
              currentVersion: status.currentVersion ?? currentVersion,
              latestVersion: info.targetFullRelease.version,
              releaseNotes: info.targetFullRelease.notesMarkdown.isNotEmpty
                  ? info.targetFullRelease.notesMarkdown
                  : null,
              isDowngrade: info.isDowngrade,
              velopackUpdate: info,
            );
          case VelopackUpdateCheckStatus.noUpdateAvailable:
            return AppUpdateCheckResult(
              status: AppUpdateCheckStatus.noUpdateAvailable,
              channelType: AppDistributionChannelType.velopack,
              deliveryMode: AppUpdateDeliveryMode.inAppVelopack,
              currentVersion: status.currentVersion ?? currentVersion,
              latestVersion: status.currentVersion ?? currentVersion,
            );
          case VelopackUpdateCheckStatus.remoteIsEmpty:
            return AppUpdateCheckResult(
              status: AppUpdateCheckStatus.remoteIsEmpty,
              channelType: AppDistributionChannelType.velopack,
              deliveryMode: AppUpdateDeliveryMode.inAppVelopack,
              currentVersion: status.currentVersion ?? currentVersion,
            );
        }
      }

      if (allowDesktopFallback && fallback != null) {
        return _checkDistributionSource(fallback!, target);
      }

      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.unavailable,
        channelType: AppDistributionChannelType.velopack,
        deliveryMode: AppUpdateDeliveryMode.none,
        currentVersion: currentVersion,
        unavailableReason:
            status.unavailableReason ??
            'Desktop app is not running from a Velopack installation.',
      );
    }

    if (fallback != null) {
      return _checkDistributionSource(fallback!, target);
    }
    return _unconfigured(target);
  }

  Future<AppUpdateCheckResult> _checkDistributionSource(
    AppDistributionSource source,
    AppDistributionPlatform target,
  ) {
    switch (source) {
      case AppStoreSource():
        return _checkAppStore(source);
      case GooglePlaySource():
        return _checkGooglePlay(source, target);
      case ExternalUrlSource():
        return _checkExternalUrl(source, target);
    }
  }

  Future<AppUpdateCheckResult> _checkAppStore(AppStoreSource source) async {
    final lookupUri = source.buildLookupUri();
    final timeout = source.timeoutMilliseconds > 0
        ? Duration(milliseconds: source.timeoutMilliseconds)
        : null;
    final getter = httpGet ?? platform_ops.defaultHttpGet;
    final response = await getter(lookupUri, const {}, timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VelopackException(
        'App Store lookup failed with HTTP ${response.statusCode}.',
      );
    }

    final decoded = _decodeJsonMap(response.body, 'App Store lookup');
    final results = decoded['results'];
    if (results is! List || results.isEmpty || results.first is! Map) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.remoteIsEmpty,
        channelType: AppDistributionChannelType.appStore,
        deliveryMode: AppUpdateDeliveryMode.storeRedirect,
        currentVersion: currentVersion,
        actionUrl: source.storeUri,
      );
    }

    final item = (results.first as Map).cast<Object?, Object?>();
    final storeVersion = item['version']?.toString().trim();
    final trackViewUrl = item['trackViewUrl']?.toString().trim();
    final releaseNotes = item['releaseNotes']?.toString();
    final resolvedStoreUri =
        (trackViewUrl != null && trackViewUrl.isNotEmpty
            ? Uri.tryParse(trackViewUrl)
            : null) ??
        source.storeUri;

    if (storeVersion == null || storeVersion.isEmpty) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.remoteIsEmpty,
        channelType: AppDistributionChannelType.appStore,
        deliveryMode: AppUpdateDeliveryMode.storeRedirect,
        currentVersion: currentVersion,
        actionUrl: resolvedStoreUri,
      );
    }

    return _compareRelease(
      channelType: AppDistributionChannelType.appStore,
      deliveryMode: AppUpdateDeliveryMode.storeRedirect,
      latestVersion: storeVersion,
      releaseNotes: releaseNotes,
      actionUrl: resolvedStoreUri,
    );
  }

  Future<AppUpdateCheckResult> _checkGooglePlay(
    GooglePlaySource source,
    AppDistributionPlatform target,
  ) async {
    AppReleaseMetadata? release;
    if (source.releaseResolver != null) {
      release = await source.releaseResolver!();
    } else if (source.manifestUrl != null &&
        source.manifestUrl!.trim().isNotEmpty) {
      release = await _fetchManifestRelease(
        manifestUrl: source.manifestUrl!,
        headers: source.headers,
        timeoutMilliseconds: source.timeoutMilliseconds,
        target: target,
      );
    } else {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.unavailable,
        channelType: AppDistributionChannelType.googlePlay,
        deliveryMode: AppUpdateDeliveryMode.storeRedirect,
        currentVersion: currentVersion,
        actionUrl: source.storeUri,
        marketUrl: source.marketUri,
        unavailableReason:
            'Configure GooglePlaySource.manifestUrl or releaseResolver to '
            'check Android versions; storeUri and marketUri are still ready '
            'to open Google Play.',
      );
    }

    if (release == null) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.remoteIsEmpty,
        channelType: AppDistributionChannelType.googlePlay,
        deliveryMode: AppUpdateDeliveryMode.storeRedirect,
        currentVersion: currentVersion,
        actionUrl: source.storeUri,
        marketUrl: source.marketUri,
      );
    }

    return _compareRelease(
      channelType: AppDistributionChannelType.googlePlay,
      deliveryMode: AppUpdateDeliveryMode.storeRedirect,
      latestVersion: release.version,
      releaseNotes: release.releaseNotes,
      isMandatory: release.isMandatory,
      actionUrl: release.downloadUrl ?? source.storeUri,
      marketUrl: source.marketUri,
    );
  }

  Future<AppUpdateCheckResult> _checkExternalUrl(
    ExternalUrlSource source,
    AppDistributionPlatform target,
  ) async {
    final defaultUri = Uri.tryParse(source.downloadUrl.trim());
    if (defaultUri == null ||
        (defaultUri.scheme != 'http' && defaultUri.scheme != 'https') ||
        defaultUri.host.isEmpty) {
      throw VelopackException(
        'Invalid ExternalUrlSource downloadUrl "${source.downloadUrl}".',
      );
    }

    AppReleaseMetadata? release;
    if (source.releaseResolver != null) {
      release = await source.releaseResolver!();
    } else if (source.manifestUrl != null &&
        source.manifestUrl!.trim().isNotEmpty) {
      release = await _fetchManifestRelease(
        manifestUrl: source.manifestUrl!,
        headers: source.headers,
        timeoutMilliseconds: source.timeoutMilliseconds,
        target: target,
      );
    } else {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.unavailable,
        channelType: AppDistributionChannelType.externalUrl,
        deliveryMode: AppUpdateDeliveryMode.externalDownload,
        currentVersion: currentVersion,
        actionUrl: defaultUri,
        unavailableReason:
            'No manifestUrl or releaseResolver configured; open actionUrl '
            'directly for manual download.',
      );
    }

    if (release == null) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.remoteIsEmpty,
        channelType: AppDistributionChannelType.externalUrl,
        deliveryMode: AppUpdateDeliveryMode.externalDownload,
        currentVersion: currentVersion,
        actionUrl: defaultUri,
      );
    }

    return _compareRelease(
      channelType: AppDistributionChannelType.externalUrl,
      deliveryMode: AppUpdateDeliveryMode.externalDownload,
      latestVersion: release.version,
      releaseNotes: release.releaseNotes,
      isMandatory: release.isMandatory,
      actionUrl: release.downloadUrl ?? defaultUri,
    );
  }

  Future<AppReleaseMetadata?> _fetchManifestRelease({
    required String manifestUrl,
    required Map<String, String> headers,
    required int timeoutMilliseconds,
    required AppDistributionPlatform target,
  }) async {
    final uri = Uri.tryParse(manifestUrl.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw VelopackException('Invalid manifest URL "$manifestUrl".');
    }
    final timeout = timeoutMilliseconds > 0
        ? Duration(milliseconds: timeoutMilliseconds)
        : null;
    final getter = httpGet ?? platform_ops.defaultHttpGet;
    final response = await getter(uri, headers, timeout);
    if (response.statusCode == 404) {
      return null;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VelopackException(
        'Manifest request to $uri failed with HTTP ${response.statusCode}.',
      );
    }

    final root = _decodeJsonMap(response.body, 'release manifest');
    Map<Object?, Object?> section = root;
    final platforms = root['platforms'];
    if (platforms is Map) {
      final candidate = platforms[target.name];
      if (candidate is Map) {
        section = candidate.cast<Object?, Object?>();
      }
    }

    final version = section['version']?.toString().trim();
    if (version == null || version.isEmpty) {
      return null;
    }
    final rawUrl =
        (section['downloadUrl'] ?? section['storeUrl'] ?? section['url'])
            ?.toString()
            .trim();
    final notes = (section['releaseNotes'] ?? section['notes'])?.toString();
    final mandatory =
        section['mandatory'] == true || section['isMandatory'] == true;
    final minOs = section['minimumOsVersion']?.toString();
    final sha256 = section['sha256']?.toString();
    final publishedRaw = section['publishedAt']?.toString();
    return AppReleaseMetadata(
      version: version,
      downloadUrl: rawUrl != null && rawUrl.isNotEmpty
          ? Uri.tryParse(rawUrl)
          : null,
      releaseNotes: notes,
      isMandatory: mandatory,
      minimumOsVersion: minOs,
      sha256: sha256,
      publishedAt: publishedRaw != null
          ? DateTime.tryParse(publishedRaw)
          : null,
    );
  }

  AppUpdateCheckResult _compareRelease({
    required AppDistributionChannelType channelType,
    required AppUpdateDeliveryMode deliveryMode,
    required String latestVersion,
    String? releaseNotes,
    bool isMandatory = false,
    Uri? actionUrl,
    Uri? marketUrl,
  }) {
    final currentRaw = currentVersion?.trim();
    if (currentRaw == null || currentRaw.isEmpty) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.unavailable,
        channelType: channelType,
        deliveryMode: deliveryMode,
        latestVersion: latestVersion,
        releaseNotes: releaseNotes,
        isMandatory: isMandatory,
        actionUrl: actionUrl,
        marketUrl: marketUrl,
        unavailableReason:
            'Provide AppDistributor(currentVersion: ...) to compare against '
            'remote version $latestVersion.',
      );
    }

    final currentParsed = AppVersion.tryParse(currentRaw);
    final latestParsed = AppVersion.tryParse(latestVersion);
    final bool isNewer;
    if (currentParsed != null && latestParsed != null) {
      isNewer = latestParsed > currentParsed;
    } else {
      isNewer = latestVersion.trim() != currentRaw;
    }

    return AppUpdateCheckResult(
      status: isNewer
          ? AppUpdateCheckStatus.updateAvailable
          : AppUpdateCheckStatus.noUpdateAvailable,
      channelType: channelType,
      deliveryMode: deliveryMode,
      currentVersion: currentRaw,
      latestVersion: latestVersion,
      releaseNotes: releaseNotes,
      isMandatory: isNewer && isMandatory,
      actionUrl: actionUrl,
      marketUrl: marketUrl,
    );
  }

  AppUpdateCheckResult _unconfigured(AppDistributionPlatform target) {
    return AppUpdateCheckResult(
      status: AppUpdateCheckStatus.unavailable,
      channelType: AppDistributionChannelType.none,
      deliveryMode: AppUpdateDeliveryMode.none,
      currentVersion: currentVersion,
      unavailableReason:
          'No distribution source configured for platform ${target.name}.',
    );
  }
}

Map<Object?, Object?> _decodeJsonMap(String body, String label) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException catch (error) {
    throw VelopackException('Invalid JSON in $label: ${error.message}');
  }
  if (decoded is! Map) {
    throw VelopackException('Expected a JSON object in $label.');
  }
  return decoded.cast<Object?, Object?>();
}
