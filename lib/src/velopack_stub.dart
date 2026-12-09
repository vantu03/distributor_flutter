// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'velopack_types.dart';

/// Provides a no-op startup hook on platforms without native interop.
void runVelopackAppHook() {}

/// Inspects a Velopack installation and manages updates from a release feed.
class VelopackClient {
  /// Creates a client for the given feed and optional installation settings.
  const VelopackClient({required this.source, this.options, this.locator});

  /// The release feed used for checks and downloads.
  final VelopackUpdateSource source;

  /// Overrides for the native update manager.
  final VelopackUpdateOptions? options;

  /// An explicit installation layout, when automatic discovery is unsuitable.
  final VelopackLocatorConfig? locator;

  /// Reports whether Velopack is available and detects the current installation.
  Future<VelopackInstallationStatus> inspect() async =>
      const VelopackInstallationStatus.unsupported(
        reason: 'Velopack auto-updates are only supported on desktop builds.',
      );

  /// Checks the configured feed for an update to the current installation.
  Future<VelopackUpdateCheckResult> checkForUpdates() async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }

  /// Downloads the selected update and optionally reports progress from 0 to 100.
  Future<void> downloadUpdates(
    VelopackUpdateInfo updateInfo, {
    void Function(int progress)? onProgress,
  }) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }

  /// Schedules the downloaded asset to be installed after the current process exits.
  Future<void> waitExitThenApplyUpdates(
    VelopackAsset asset, {
    bool silent = false,
    bool restart = true,
    List<String> restartArgs = const [],
  }) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }
}
