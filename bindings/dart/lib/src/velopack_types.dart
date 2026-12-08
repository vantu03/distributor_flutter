/// Pure-Dart data models for the official Velopack C API.
library;

final class VelopackAsset {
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

  final String packageId;
  final String version;
  final String type;
  final String fileName;
  final String sha1;
  final String sha256;
  final int size;
  final String notesMarkdown;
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

final class VelopackUpdateInfo {
  const VelopackUpdateInfo({
    required this.targetFullRelease,
    this.baseRelease,
    this.deltasToTarget = const [],
    this.isDowngrade = false,
  });

  final VelopackAsset targetFullRelease;
  final VelopackAsset? baseRelease;
  final List<VelopackAsset> deltasToTarget;
  final bool isDowngrade;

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

final class VelopackUpdateOptions {
  const VelopackUpdateOptions({
    this.allowVersionDowngrade = false,
    this.explicitChannel,
    this.maximumDeltasBeforeFallback = 10,
  });

  final bool allowVersionDowngrade;
  final String? explicitChannel;
  final int maximumDeltasBeforeFallback;
}

final class VelopackLocatorConfig {
  const VelopackLocatorConfig({
    required this.rootAppDir,
    required this.updateExePath,
    required this.packagesDir,
    required this.manifestPath,
    required this.currentBinaryDir,
    this.isPortable = true,
  });

  final String rootAppDir;
  final String updateExePath;
  final String packagesDir;
  final String manifestPath;
  final String currentBinaryDir;
  final bool isPortable;
}

sealed class VelopackUpdateSource {
  const VelopackUpdateSource();

  String get location;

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

final class VelopackGitHubSource extends VelopackUpdateSource {
  const VelopackGitHubSource({
    required this.repoUrl,
    this.accessToken,
    this.prerelease = false,
  });

  final String repoUrl;
  final String? accessToken;
  final bool prerelease;

  @override
  String get location => repoUrl;
}

final class VelopackHttpSource extends VelopackUpdateSource {
  const VelopackHttpSource({
    required this.url,
    this.timeoutMilliseconds = 0,
  });

  final String url;
  final int timeoutMilliseconds;

  @override
  String get location => url;
}

final class VelopackFileSource extends VelopackUpdateSource {
  const VelopackFileSource({required this.path});

  final String path;

  @override
  String get location => path;
}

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

  const VelopackInstallationStatus.notInstalled({String? reason})
    : this._(
        isSupported: true,
        isInstalled: false,
        unavailableReason: reason,
      );

  const VelopackInstallationStatus.unsupported({String? reason})
    : this._(
        isSupported: false,
        isInstalled: false,
        unavailableReason: reason,
      );

  final bool isSupported;
  final bool isInstalled;
  final String? appId;
  final String? currentVersion;
  final bool isPortable;
  final VelopackAsset? pendingRestartAsset;
  final String? unavailableReason;
}

enum VelopackUpdateCheckStatus {
  updateAvailable,
  noUpdateAvailable,
  remoteIsEmpty,
}

final class VelopackUpdateCheckResult {
  const VelopackUpdateCheckResult({
    required this.status,
    this.updateInfo,
  });

  final VelopackUpdateCheckStatus status;
  final VelopackUpdateInfo? updateInfo;
}

class VelopackException implements Exception {
  const VelopackException(this.message, {this.isLibraryUnavailable = false});

  final String message;
  final bool isLibraryUnavailable;

  @override
  String toString() => 'VelopackException: $message';
}
