// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'velopack_types.dart';

/// Provides a no-op startup hook on platforms without native interop.
void runVelopackAppHook([VelopackAppOptions? options]) {}

/// Provides no-op startup lifecycle access on platforms without native interop.
final class VelopackApp {
  VelopackApp._();

  /// Returns empty startup events on unsupported platforms.
  static VelopackStartupEvents get startupEvents =>
      const VelopackStartupEvents();

  /// No-op on platforms without native desktop interop.
  static VelopackStartupEvents run([VelopackAppOptions? options]) =>
      const VelopackStartupEvents();
}

/// Diagnostic logging hub stub on platforms without native interop.
final class VelopackLogger {
  VelopackLogger._();

  static final List<VelopackLogEntry> _recent = <VelopackLogEntry>[];
  static final StreamController<VelopackLogEntry> _controller =
      StreamController<VelopackLogEntry>.broadcast();

  /// Always `false` on platforms without native interop.
  static bool get isNativeBridgeAvailable => false;

  /// An unmodifiable snapshot of recent diagnostic log entries.
  static List<VelopackLogEntry> get recentEntries =>
      List<VelopackLogEntry>.unmodifiable(_recent);

  /// A broadcast stream of diagnostic log entries.
  static Stream<VelopackLogEntry> get stream => _controller.stream;

  /// No-op on platforms without native interop.
  static void setListener(
    void Function(VelopackLogEntry entry)? listener, {
    bool replayRecent = true,
  }) {}

  /// Clears the in-memory log buffer.
  static void clear() {
    _recent.clear();
  }

  /// No-op on platforms without native interop.
  static void dispose() {}
}

/// Inspects a Velopack installation and manages updates from a release feed.
class VelopackClient {
  /// Creates a client for the given feed and optional installation settings.
  const VelopackClient({required this.source, this.options, this.locator});

  /// The release feed used for checks and downloads.
  final VelopackUpdateSource source;

  /// Default overrides for the native update manager.
  final VelopackUpdateOptions? options;

  /// An explicit installation layout, when automatic discovery is unsuitable.
  final VelopackLocatorConfig? locator;

  /// Returns a copy of this client with the given fields replaced.
  VelopackClient copyWith({
    VelopackUpdateSource? source,
    VelopackUpdateOptions? options,
    bool clearOptions = false,
    VelopackLocatorConfig? locator,
    bool clearLocator = false,
  }) {
    return VelopackClient(
      source: source ?? this.source,
      options: clearOptions ? null : (options ?? this.options),
      locator: clearLocator ? null : (locator ?? this.locator),
    );
  }

  /// Reports whether Velopack is available and detects the current installation.
  Future<VelopackInstallationStatus> inspect({
    VelopackUpdateOptions? options,
  }) async => const VelopackInstallationStatus.unsupported(
    reason: 'Velopack auto-updates are only supported on desktop builds.',
  );

  /// Checks the configured feed for an update to the current installation.
  Future<VelopackUpdateCheckResult> checkForUpdates({
    VelopackUpdateOptions? options,
  }) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }

  /// Convenience helper that returns `true` when an update is available.
  Future<bool> isUpdateAvailable({VelopackUpdateOptions? options}) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }

  /// Downloads the selected update and optionally reports progress from 0 to 100.
  Future<void> downloadUpdates(
    VelopackUpdateInfo updateInfo, {
    void Function(int progress)? onProgress,
    VelopackUpdateOptions? options,
  }) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }

  /// Downloads [updateInfo] and streams progress values from `0` to `100`.
  Stream<int> downloadUpdatesStream(
    VelopackUpdateInfo updateInfo, {
    VelopackUpdateOptions? options,
  }) => Stream<int>.error(
    const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    ),
  );

  /// Checks for updates and, if one is available, downloads it.
  Future<VelopackUpdateInfo?> checkAndDownloadUpdates({
    void Function(int progress)? onProgress,
    VelopackUpdateOptions? options,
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
    VelopackUpdateOptions? options,
  }) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }

  /// Schedules [asset] to be applied and restarts after exit.
  Future<bool> applyUpdatesAndRestart(
    VelopackAsset asset, {
    bool silent = false,
    List<String> restartArgs = const [],
    FutureOr<bool> Function()? onBeforeExit,
    FutureOr<void> Function()? onExit,
    bool exitProcess = true,
    VelopackUpdateOptions? options,
  }) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }

  /// Schedules [asset] to be applied and exits without restarting.
  Future<bool> applyUpdatesAndExit(
    VelopackAsset asset, {
    bool silent = false,
    FutureOr<bool> Function()? onBeforeExit,
    FutureOr<void> Function()? onExit,
    bool exitProcess = true,
    VelopackUpdateOptions? options,
  }) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }
}
