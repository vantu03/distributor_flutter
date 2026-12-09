// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'velopack_bindings.g.dart' as c;
import 'velopack_custom_source_server.dart';
import 'velopack_native_bridge.dart';
import 'velopack_types.dart';

bool get _isDesktopHost =>
    Platform.isLinux || Platform.isWindows || Platform.isMacOS;

/// Invokes the official Velopack startup hook (`vpkc_app_run`).
///
/// For Flutter desktop apps depending on `package:distributor_flutter`, this
/// hook runs automatically before `main()` / GUI initialization. Non-Flutter
/// hosts or custom entrypoints with `VELOPACK_DISABLE_AUTO_HOOK` set can call
/// [runVelopackAppHook] (or [VelopackApp.run]) at startup.
void runVelopackAppHook([VelopackAppOptions? options]) {
  VelopackApp.run(options);
}

/// Manages Velopack startup lifecycle state and manual startup execution.
///
/// In standard Flutter desktop builds, the native plugin runs `vpkc_app_run`
/// before the Dart VM boots so installer/update/uninstall fast hooks exit
/// cleanly without opening a GUI window. During that pre-GUI run, the plugin
/// captures `firstRun` and `restarted` events (which Velopack otherwise clears
/// from process environment variables) so Dart code can still inspect them via
/// [startupEvents].
final class VelopackApp {
  VelopackApp._();

  static VelopackStartupEvents? _manualEvents;

  /// Returns startup lifecycle facts captured either by the automatic native
  /// pre-GUI hook or by a manual call to [run].
  static VelopackStartupEvents get startupEvents {
    if (_manualEvents != null) {
      return _manualEvents!;
    }
    final bridge = DistributorNativeBridge.instance;
    if (bridge != null) {
      return bridge.readStartupState();
    }
    return const VelopackStartupEvents();
  }

  /// Runs the Velopack startup hook synchronously on the current isolate.
  ///
  /// When [options] are supplied, applies `autoApplyOnStartup`, `args`,
  /// `locator`, `onFirstRun`, and `onRestarted` safely for the duration of the
  /// call and clears temporary native hook pointers in `finally` before closing
  /// the underlying `NativeCallable.isolateLocal` trampolines.
  ///
  /// Note that `vpkc_app_run` may terminate the process immediately if invoked
  /// with Velopack installer CLI flags (`--veloapp-*`) or when a downloaded
  /// update is auto-applied on startup.
  static VelopackStartupEvents run([VelopackAppOptions? options]) {
    if (!_isDesktopHost) {
      return const VelopackStartupEvents();
    }

    var isFirstRun = false;
    String? firstRunVersion;
    var isRestarted = false;
    String? restartedVersion;

    ffi.NativeCallable<c.vpkc_hook_callback_tFunction>? firstRunCallable;
    ffi.NativeCallable<c.vpkc_hook_callback_tFunction>? restartedCallable;
    final setAutoApply = options?.autoApplyOnStartup != null;
    final setLocator = options?.locator != null;

    VelopackLogger._emitClient(
      VelopackLogLevel.debug,
      'Running VelopackApp startup hook manually.',
    );

    try {
      using((arena) {
        if (options?.autoApplyOnStartup != null) {
          c.vpkc_app_set_auto_apply_on_startup(options!.autoApplyOnStartup!);
        }

        if (options?.args != null) {
          final args = options!.args!;
          if (args.isEmpty) {
            c.vpkc_app_set_args(ffi.nullptr, 0);
          } else {
            final cArgs = arena<ffi.Pointer<ffi.Char>>(args.length);
            for (var i = 0; i < args.length; i++) {
              cArgs[i] = args[i].toNativeUtf8(allocator: arena).cast();
            }
            c.vpkc_app_set_args(cArgs, args.length);
          }
        }

        if (options?.locator != null) {
          final cLocator = _allocLocatorConfig(arena, options!.locator!);
          c.vpkc_app_set_locator(cLocator);
        }

        firstRunCallable =
            ffi.NativeCallable<c.vpkc_hook_callback_tFunction>.isolateLocal((
              ffi.Pointer<ffi.Void> _,
              ffi.Pointer<ffi.Char> versionPtr,
            ) {
              isFirstRun = true;
              final version = _readCString(versionPtr);
              firstRunVersion = version.isEmpty ? null : version;
              options?.onFirstRun?.call(version);
            });

        restartedCallable =
            ffi.NativeCallable<c.vpkc_hook_callback_tFunction>.isolateLocal((
              ffi.Pointer<ffi.Void> _,
              ffi.Pointer<ffi.Char> versionPtr,
            ) {
              isRestarted = true;
              final version = _readCString(versionPtr);
              restartedVersion = version.isEmpty ? null : version;
              options?.onRestarted?.call(version);
            });

        c.vpkc_app_set_hook_first_run(firstRunCallable!.nativeFunction);
        c.vpkc_app_set_hook_restarted(restartedCallable!.nativeFunction);

        c.vpkc_app_run(ffi.nullptr);
      });
    } on ArgumentError catch (error) {
      throw VelopackException(
        'Velopack native library is unavailable: $error',
        isLibraryUnavailable: true,
      );
    } finally {
      try {
        c.vpkc_app_set_hook_first_run(ffi.nullptr);
        c.vpkc_app_set_hook_restarted(ffi.nullptr);
        if (setLocator) {
          c.vpkc_app_set_locator(ffi.nullptr);
        }
        if (setAutoApply) {
          c.vpkc_app_set_auto_apply_on_startup(true);
        }
      } on ArgumentError {
        // Ignore cleanup when native library could not be resolved.
      }
      firstRunCallable?.close();
      restartedCallable?.close();
    }

    final events = VelopackStartupEvents(
      didAutoHookRun: false,
      isFirstRun: isFirstRun,
      firstRunVersion: firstRunVersion,
      isRestartedAfterUpdate: isRestarted,
      restartedVersion: restartedVersion,
      wasAutoApplyDisabled: options?.autoApplyOnStartup == false,
    );
    _manualEvents = events;
    return events;
  }
}

/// Diagnostic logging hub combining native `velopack_libc` logs (via the
/// thread-safe C plugin trampoline) and Dart client lifecycle logs.
///
/// In Flutter desktop apps, the native C trampoline captures logs starting from
/// the pre-GUI startup hook and safely copies native strings before delivering
/// them asynchronously to Dart. In non-Flutter Dart VM processes where the
/// plugin library is not loaded, [isNativeBridgeAvailable] is `false` and
/// [stream] / [recentEntries] continue to report Dart client diagnostics.
final class VelopackLogger {
  VelopackLogger._();

  static const int _maxRecentEntries = 200;

  static final List<VelopackLogEntry> _recent = <VelopackLogEntry>[];
  static StreamController<VelopackLogEntry>? _controller;
  static void Function(VelopackLogEntry entry)? _directListener;
  static bool _nativeAttached = false;
  static bool _startupLogsReplayed = false;

  /// Whether the thread-safe native plugin log bridge is available in this
  /// process.
  static bool get isNativeBridgeAvailable =>
      DistributorNativeBridge.instance != null;

  /// An unmodifiable snapshot of recent diagnostic log entries.
  static List<VelopackLogEntry> get recentEntries =>
      List<VelopackLogEntry>.unmodifiable(_recent);

  /// A broadcast stream of diagnostic log entries.
  ///
  /// Listening automatically attaches the native log trampoline when available
  /// and replays buffered startup logs once.
  static Stream<VelopackLogEntry> get stream {
    _controller ??= StreamController<VelopackLogEntry>.broadcast(
      onListen: _ensureNativeAttached,
      onCancel: _maybeDetachNative,
    );
    return _controller!.stream;
  }

  /// Registers or clears a direct callback for diagnostic log entries.
  ///
  /// When [listener] is non-null and [replayRecent] is `true`, previously
  /// buffered entries (including pre-GUI native startup logs when available)
  /// are delivered to [listener]. Pass `null` to clear the direct listener.
  static void setListener(
    void Function(VelopackLogEntry entry)? listener, {
    bool replayRecent = true,
  }) {
    _directListener = listener;
    if (listener != null) {
      if (replayRecent) {
        for (final entry in List<VelopackLogEntry>.of(_recent)) {
          listener(entry);
        }
      }
      _ensureNativeAttached();
    } else if (_controller == null || !_controller!.hasListener) {
      _detachNative();
    }
  }

  /// Clears the in-memory Dart log buffer.
  static void clear() {
    _recent.clear();
  }

  /// Detaches the native log trampoline and clears active listeners.
  static void dispose() {
    _directListener = null;
    _detachNative();
    _controller?.close();
    _controller = null;
    _startupLogsReplayed = false;
  }

  static void _ensureNativeAttached() {
    if (_nativeAttached) return;
    final bridge = DistributorNativeBridge.instance;
    if (bridge == null) return;
    final replay = !_startupLogsReplayed;
    _nativeAttached = bridge.attachLogger((level, message) {
      _record(
        VelopackLogEntry(
          level: level,
          message: message,
          timestamp: DateTime.now(),
          source: VelopackLogSource.native,
        ),
      );
    }, replayBuffered: replay);
    if (_nativeAttached) {
      _startupLogsReplayed = true;
    }
  }

  static void _maybeDetachNative() {
    if (_directListener != null) return;
    if (_controller != null && _controller!.hasListener) return;
    _detachNative();
  }

  static void _detachNative() {
    if (!_nativeAttached) return;
    DistributorNativeBridge.instance?.detachLogger();
    _nativeAttached = false;
  }

  static void _emitClient(VelopackLogLevel level, String message) {
    _record(
      VelopackLogEntry(
        level: level,
        message: message,
        timestamp: DateTime.now(),
        source: VelopackLogSource.client,
      ),
    );
  }

  static void _record(VelopackLogEntry entry) {
    if (_recent.length >= _maxRecentEntries) {
      _recent.removeAt(0);
    }
    _recent.add(entry);
    final listener = _directListener;
    if (listener != null) {
      listener(entry);
    }
    final controller = _controller;
    if (controller != null && !controller.isClosed) {
      controller.add(entry);
    }
  }
}

/// Inspects a Velopack installation and manages updates from a release feed.
class VelopackClient {
  /// Creates a client for the given feed and optional installation settings.
  const VelopackClient({required this.source, this.options, this.locator});

  static bool _downloadInProgress = false;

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
  Future<VelopackInstallationStatus> inspect({VelopackUpdateOptions? options}) {
    final effectiveOptions = options ?? this.options;
    // inspect() only reads local installation metadata and never fetches from
    // the remote source, so a custom Dart source needs no loopback server.
    final nativeSource = source is VelopackCustomSource
        ? const VelopackHttpSource(url: 'http://127.0.0.1')
        : source;
    _validateSource(nativeSource);
    return _runInspectInIsolate(
      source: nativeSource,
      options: effectiveOptions,
      locator: locator,
    );
  }

  /// Checks the configured feed for an update to the current installation.
  Future<VelopackUpdateCheckResult> checkForUpdates({
    VelopackUpdateOptions? options,
  }) async {
    final effectiveOptions = options ?? this.options;
    VelopackLogger._emitClient(
      VelopackLogLevel.info,
      'Checking for updates from ${source.location}'
      '${effectiveOptions?.explicitChannel != null ? ' (channel: ${effectiveOptions!.explicitChannel})' : ''}.',
    );

    if (source case final VelopackCustomSource custom) {
      final server = await CustomSourceLoopbackServer.start(custom);
      try {
        final result = await _runWithPosixTimeoutFallback(
          source: server.toHttpSource(),
          run: (effectiveSource) => _runCheckInIsolate(
            source: effectiveSource,
            options: effectiveOptions,
            locator: locator,
          ),
        );
        _logCheckResult(result);
        return result;
      } on VelopackException catch (error) {
        final callbackError = server.lastCallbackError;
        if (callbackError != null) {
          final wrapped = VelopackException(
            'Custom source fetchReleaseFeed failed: $callbackError',
          );
          VelopackLogger._emitClient(VelopackLogLevel.error, wrapped.message);
          throw wrapped;
        }
        VelopackLogger._emitClient(VelopackLogLevel.error, error.message);
        rethrow;
      } finally {
        await server.close();
      }
    }

    _validateSource(source);
    try {
      final result = await _runWithPosixTimeoutFallback(
        source: source,
        run: (effectiveSource) => _runCheckInIsolate(
          source: effectiveSource,
          options: effectiveOptions,
          locator: locator,
        ),
      );
      _logCheckResult(result);
      return result;
    } on VelopackException catch (error) {
      VelopackLogger._emitClient(VelopackLogLevel.error, error.message);
      rethrow;
    }
  }

  /// Convenience helper that returns `true` when an update is available.
  Future<bool> isUpdateAvailable({VelopackUpdateOptions? options}) async {
    final result = await checkForUpdates(options: options);
    return result.hasUpdate;
  }

  /// Downloads the selected update and optionally reports progress from `0` to
  /// `100` in real time.
  ///
  /// Throws a [VelopackException] with [VelopackException.isOperationInProgress]
  /// set to `true` if another download is already active in this process.
  Future<void> downloadUpdates(
    VelopackUpdateInfo updateInfo, {
    void Function(int progress)? onProgress,
    VelopackUpdateOptions? options,
  }) async {
    _ensureDesktopSupported();
    if (_downloadInProgress) {
      throw const VelopackException(
        'Another Velopack download is already in progress.',
        isOperationInProgress: true,
      );
    }

    final effectiveOptions = options ?? this.options;
    _downloadInProgress = true;
    VelopackLogger._emitClient(
      VelopackLogLevel.info,
      'Downloading update ${updateInfo.targetFullRelease.version} '
      '(${updateInfo.estimatedDownloadBytes} bytes estimated).',
    );

    CustomSourceLoopbackServer? customServer;
    ffi.NativeCallable<c.vpkc_progress_callback_tFunction>? progressCallable;
    var progressAddress = 0;
    var highestProgress = -1;

    void emitProgress(int raw) {
      if (onProgress == null) return;
      final clamped = raw.clamp(0, 100);
      if (clamped > highestProgress) {
        highestProgress = clamped;
        onProgress(clamped);
      }
    }

    if (onProgress != null) {
      progressCallable =
          ffi.NativeCallable<c.vpkc_progress_callback_tFunction>.listener((
            ffi.Pointer<ffi.Void> _,
            int progress,
          ) {
            emitProgress(progress);
          });
      progressAddress = progressCallable.nativeFunction.address;
    }

    try {
      final VelopackUpdateSource nativeSource;
      if (source case final VelopackCustomSource custom) {
        customServer = await CustomSourceLoopbackServer.start(
          custom,
          updateInfo: updateInfo,
        );
        nativeSource = customServer.toHttpSource();
      } else {
        _validateSource(source);
        nativeSource = source;
      }

      await _runWithPosixTimeoutFallback(
        source: nativeSource,
        run: (effectiveSource) => _runDownloadInIsolate(
          source: effectiveSource,
          options: effectiveOptions,
          locator: locator,
          updateInfo: updateInfo,
          progressCallbackAddress: progressAddress,
        ),
      );

      // Allow any trailing NativeCallable.listener progress messages queued
      // before Isolate.run completed to flush before completing with 100.
      if (progressCallable != null) {
        await Future<void>.delayed(Duration.zero);
        if (highestProgress < 100) {
          emitProgress(100);
        }
      }

      VelopackLogger._emitClient(
        VelopackLogLevel.info,
        'Download completed for ${updateInfo.targetFullRelease.version}.',
      );
    } on VelopackException catch (error) {
      final callbackError = customServer?.lastCallbackError;
      if (callbackError != null) {
        final wrapped = VelopackException(
          'Custom source downloadAsset failed: $callbackError',
        );
        VelopackLogger._emitClient(VelopackLogLevel.error, wrapped.message);
        throw wrapped;
      }
      VelopackLogger._emitClient(VelopackLogLevel.error, error.message);
      rethrow;
    } finally {
      _downloadInProgress = false;
      progressCallable?.close();
      await customServer?.close();
    }
  }

  /// Downloads [updateInfo] and streams real-time progress values from `0` to
  /// `100`.
  ///
  /// The download begins when the returned single-subscription stream is
  /// listened to. Cancelling the subscription stops delivering progress events
  /// without closing the native callback prematurely while the native download
  /// finishes cleanly.
  Stream<int> downloadUpdatesStream(
    VelopackUpdateInfo updateInfo, {
    VelopackUpdateOptions? options,
  }) {
    late final StreamController<int> controller;
    var cancelled = false;
    var started = false;

    controller = StreamController<int>(
      onListen: () {
        if (started) return;
        started = true;
        unawaited(() async {
          try {
            await downloadUpdates(
              updateInfo,
              options: options,
              onProgress: (progress) {
                if (!cancelled && !controller.isClosed) {
                  controller.add(progress);
                }
              },
            );
          } catch (error, stackTrace) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(error, stackTrace);
            }
          } finally {
            if (!controller.isClosed) {
              await controller.close();
            }
          }
        }());
      },
      onCancel: () {
        cancelled = true;
      },
    );

    return controller.stream;
  }

  /// Checks for updates and, if one is available, downloads it in a single
  /// session.
  ///
  /// Returns the downloaded [VelopackUpdateInfo], or `null` when no update is
  /// available. For [VelopackFlowSource], performing check and download in one
  /// session avoids an extra manifest round-trip.
  Future<VelopackUpdateInfo?> checkAndDownloadUpdates({
    void Function(int progress)? onProgress,
    VelopackUpdateOptions? options,
  }) async {
    _ensureDesktopSupported();
    if (_downloadInProgress) {
      throw const VelopackException(
        'Another Velopack download is already in progress.',
        isOperationInProgress: true,
      );
    }

    final effectiveOptions = options ?? this.options;
    _downloadInProgress = true;
    VelopackLogger._emitClient(
      VelopackLogLevel.info,
      'Checking and downloading updates from ${source.location}.',
    );

    CustomSourceLoopbackServer? customServer;
    ffi.NativeCallable<c.vpkc_progress_callback_tFunction>? progressCallable;
    var progressAddress = 0;
    var highestProgress = -1;

    void emitProgress(int raw) {
      if (onProgress == null) return;
      final clamped = raw.clamp(0, 100);
      if (clamped > highestProgress) {
        highestProgress = clamped;
        onProgress(clamped);
      }
    }

    if (onProgress != null) {
      progressCallable =
          ffi.NativeCallable<c.vpkc_progress_callback_tFunction>.listener((
            ffi.Pointer<ffi.Void> _,
            int progress,
          ) {
            emitProgress(progress);
          });
      progressAddress = progressCallable.nativeFunction.address;
    }

    try {
      final VelopackUpdateSource nativeSource;
      if (source case final VelopackCustomSource custom) {
        customServer = await CustomSourceLoopbackServer.start(custom);
        nativeSource = customServer.toHttpSource();
      } else {
        _validateSource(source);
        nativeSource = source;
      }

      final result = await _runWithPosixTimeoutFallback(
        source: nativeSource,
        run: (effectiveSource) => _runCheckAndDownloadInIsolate(
          source: effectiveSource,
          options: effectiveOptions,
          locator: locator,
          progressCallbackAddress: progressAddress,
        ),
      );

      if (result != null && progressCallable != null) {
        await Future<void>.delayed(Duration.zero);
        if (highestProgress < 100) {
          emitProgress(100);
        }
      }

      if (result == null) {
        VelopackLogger._emitClient(
          VelopackLogLevel.info,
          'No update available to download.',
        );
      } else {
        VelopackLogger._emitClient(
          VelopackLogLevel.info,
          'Checked and downloaded update ${result.targetFullRelease.version}.',
        );
      }
      return result;
    } on VelopackException catch (error) {
      final callbackError = customServer?.lastCallbackError;
      if (callbackError != null) {
        final wrapped = VelopackException(
          'Custom source failed during checkAndDownloadUpdates: $callbackError',
        );
        VelopackLogger._emitClient(VelopackLogLevel.error, wrapped.message);
        throw wrapped;
      }
      VelopackLogger._emitClient(VelopackLogLevel.error, error.message);
      rethrow;
    } finally {
      _downloadInProgress = false;
      progressCallable?.close();
      await customServer?.close();
    }
  }

  /// Schedules the downloaded [asset] to be installed after the current process
  /// exits.
  Future<void> waitExitThenApplyUpdates(
    VelopackAsset asset, {
    bool silent = false,
    bool restart = true,
    List<String> restartArgs = const [],
    VelopackUpdateOptions? options,
  }) async {
    final effectiveOptions = options ?? this.options;
    final nativeSource = source is VelopackCustomSource
        ? const VelopackHttpSource(url: 'http://127.0.0.1')
        : source;
    _validateSource(nativeSource);
    VelopackLogger._emitClient(
      VelopackLogLevel.info,
      'Scheduling update ${asset.version} (restart: $restart, silent: $silent).',
    );
    try {
      await _runApplyInIsolate(
        source: nativeSource,
        options: effectiveOptions,
        locator: locator,
        asset: asset,
        silent: silent,
        restart: restart,
        restartArgs: restartArgs,
      );
    } on VelopackException catch (error) {
      VelopackLogger._emitClient(VelopackLogLevel.error, error.message);
      rethrow;
    }
  }

  /// Schedules [asset] to be applied and restarts the application once this
  /// process exits.
  ///
  /// When [onBeforeExit] is provided, it is awaited **before** launching the
  /// Velopack updater so the application can flush state, prompt for unsaved
  /// changes, close windows, or release native resources. Returning `false`
  /// from [onBeforeExit] cancels the operation cleanly without launching the
  /// updater or exiting.
  ///
  /// After [waitExitThenApplyUpdates] succeeds, [onExit] is awaited if
  /// provided; otherwise `exit(0)` is called unless [exitProcess] is `false`.
  /// Returns `true` if the update was scheduled (and shutdown initiated), or
  /// `false` if cancelled by [onBeforeExit].
  Future<bool> applyUpdatesAndRestart(
    VelopackAsset asset, {
    bool silent = false,
    List<String> restartArgs = const [],
    FutureOr<bool> Function()? onBeforeExit,
    FutureOr<void> Function()? onExit,
    bool exitProcess = true,
    VelopackUpdateOptions? options,
  }) => _applyWithGracefulExit(
    asset,
    silent: silent,
    restart: true,
    restartArgs: restartArgs,
    onBeforeExit: onBeforeExit,
    onExit: onExit,
    exitProcess: exitProcess,
    options: options,
  );

  /// Schedules [asset] to be applied and exits the application without
  /// restarting.
  ///
  /// When [onBeforeExit] is provided, it is awaited **before** launching the
  /// Velopack updater so the application can save state and release resources.
  /// Returning `false` cancels cleanly without launching the updater or
  /// exiting.
  ///
  /// After [waitExitThenApplyUpdates] succeeds, [onExit] is awaited if
  /// provided; otherwise `exit(0)` is called unless [exitProcess] is `false`.
  /// Returns `true` if the update was scheduled, or `false` if cancelled.
  Future<bool> applyUpdatesAndExit(
    VelopackAsset asset, {
    bool silent = false,
    FutureOr<bool> Function()? onBeforeExit,
    FutureOr<void> Function()? onExit,
    bool exitProcess = true,
    VelopackUpdateOptions? options,
  }) => _applyWithGracefulExit(
    asset,
    silent: silent,
    restart: false,
    restartArgs: const [],
    onBeforeExit: onBeforeExit,
    onExit: onExit,
    exitProcess: exitProcess,
    options: options,
  );

  Future<bool> _applyWithGracefulExit(
    VelopackAsset asset, {
    required bool silent,
    required bool restart,
    required List<String> restartArgs,
    required FutureOr<bool> Function()? onBeforeExit,
    required FutureOr<void> Function()? onExit,
    required bool exitProcess,
    required VelopackUpdateOptions? options,
  }) async {
    if (onBeforeExit != null) {
      final proceed = await onBeforeExit();
      if (!proceed) {
        VelopackLogger._emitClient(
          VelopackLogLevel.info,
          'Update application for ${asset.version} cancelled by onBeforeExit.',
        );
        return false;
      }
    }

    await waitExitThenApplyUpdates(
      asset,
      silent: silent,
      restart: restart,
      restartArgs: restartArgs,
      options: options,
    );

    if (onExit != null) {
      await onExit();
    } else if (exitProcess) {
      exit(0);
    }
    return true;
  }

  void _logCheckResult(VelopackUpdateCheckResult result) {
    switch (result.status) {
      case VelopackUpdateCheckStatus.updateAvailable:
        VelopackLogger._emitClient(
          VelopackLogLevel.info,
          'Update available: ${result.updateInfo?.targetFullRelease.version}.',
        );
      case VelopackUpdateCheckStatus.noUpdateAvailable:
        VelopackLogger._emitClient(
          VelopackLogLevel.info,
          'Application is already up to date.',
        );
      case VelopackUpdateCheckStatus.remoteIsEmpty:
        VelopackLogger._emitClient(
          VelopackLogLevel.info,
          'Remote release feed is empty for the selected channel.',
        );
    }
  }
}

void _validateSource(VelopackUpdateSource source) {
  switch (source) {
    case VelopackGitHubSource():
      _requireHttpUri(source.repoUrl, 'GitHub repository URL');
    case VelopackGitLabSource():
      _requireHttpUri(source.repoUrl, 'GitLab API URL');
    case VelopackGiteaSource():
      _requireHttpUri(source.repoUrl, 'Gitea repository URL');
    case VelopackFlowSource():
      if (source.baseUri != null) {
        _requireHttpUri(source.baseUri!, 'Velopack Flow base URI');
      }
    case VelopackHttpSource():
      _requireHttpUri(source.url, 'HTTP feed URL');
      if (source.timeoutMilliseconds < 0) {
        throw const VelopackException(
          'HTTP timeoutMilliseconds must not be negative.',
        );
      }
      for (final entry in source.headers.entries) {
        final name = entry.key;
        final value = entry.value;
        if (name.trim().isEmpty) {
          throw const VelopackException('HTTP header name must not be empty.');
        }
        if (_hasInvalidHeaderChars(name) || _hasInvalidHeaderChars(value)) {
          throw VelopackException(
            'HTTP header "$name" contains invalid control characters.',
          );
        }
      }
    case VelopackFileSource():
      if (source.path.trim().isEmpty) {
        throw const VelopackException(
          'Local file source path must not be empty.',
        );
      }
    case VelopackCustomSource():
      break;
  }
}

void _requireHttpUri(String raw, String label) {
  final trimmed = raw.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    throw VelopackException(
      'Invalid $label "$raw": expected an absolute http:// or https:// URL.',
    );
  }
}

bool _hasInvalidHeaderChars(String value) =>
    value.contains('\r') || value.contains('\n') || value.contains('\x00');

bool _isInterruptedSyscallError(VelopackException error) {
  final msg = error.message;
  return msg.contains('kind: Interrupted') ||
      msg.contains('Interrupted system call');
}

/// Workaround for `velopack_libc 1.2.161` bundling `ureq < 3.5.0` (upstream
/// `algesten/ureq#1205`): on POSIX systems where the Dart VM sends periodic
/// `SIGPROF` signals (debug/profile/test builds), timed socket reads configured
/// via `vpkc_http_options_t.TimeoutMilliseconds` can fail with `EINTR`
/// (`Interrupted system call`). When that exact error occurs, retries once with
/// native timeout disabled (`0`, allowing `SA_RESTART`) and enforces the
/// timeout on the Dart side.
Future<T> _runWithPosixTimeoutFallback<T>({
  required VelopackUpdateSource source,
  required Future<T> Function(VelopackUpdateSource effectiveSource) run,
}) async {
  try {
    return await run(source);
  } on VelopackException catch (error) {
    if ((Platform.isLinux || Platform.isMacOS) &&
        source is VelopackHttpSource &&
        source.timeoutMilliseconds > 0 &&
        _isInterruptedSyscallError(error)) {
      VelopackLogger._emitClient(
        VelopackLogLevel.debug,
        'Native HTTP timed request hit EINTR; retrying with Dart-managed '
        '${source.timeoutMilliseconds}ms timeout.',
      );
      final untimed = VelopackHttpSource(
        url: source.url,
        headers: source.headers,
        timeoutMilliseconds: 0,
      );
      return run(untimed).timeout(
        Duration(milliseconds: source.timeoutMilliseconds),
        onTimeout: () => throw VelopackException(
          'HTTP request timed out after ${source.timeoutMilliseconds} ms.',
        ),
      );
    }
    rethrow;
  }
}

Future<VelopackInstallationStatus> _runInspectInIsolate({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
}) => Isolate.run(
  () => _inspectSync(source: source, options: options, locator: locator),
);

Future<VelopackUpdateCheckResult> _runCheckInIsolate({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
}) => Isolate.run(
  () =>
      _checkForUpdatesSync(source: source, options: options, locator: locator),
);

Future<void> _runDownloadInIsolate({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
  required VelopackUpdateInfo updateInfo,
  required int progressCallbackAddress,
}) => Isolate.run(
  () => _downloadUpdatesSync(
    source: source,
    options: options,
    locator: locator,
    updateInfo: updateInfo,
    progressCallbackAddress: progressCallbackAddress,
  ),
);

Future<VelopackUpdateInfo?> _runCheckAndDownloadInIsolate({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
  required int progressCallbackAddress,
}) => Isolate.run(
  () => _checkAndDownloadUpdatesSync(
    source: source,
    options: options,
    locator: locator,
    progressCallbackAddress: progressCallbackAddress,
  ),
);

Future<void> _runApplyInIsolate({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
  required VelopackAsset asset,
  required bool silent,
  required bool restart,
  required List<String> restartArgs,
}) => Isolate.run(
  () => _waitExitThenApplyUpdatesSync(
    source: source,
    options: options,
    locator: locator,
    asset: asset,
    silent: silent,
    restart: restart,
    restartArgs: restartArgs,
  ),
);

void _ensureDesktopSupported() {
  if (!_isDesktopHost) {
    throw const VelopackException(
      'Velopack is only supported on Linux, Windows, and macOS desktop.',
      isLibraryUnavailable: true,
    );
  }
}

VelopackInstallationStatus _inspectSync({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
}) {
  if (!_isDesktopHost) {
    return const VelopackInstallationStatus.unsupported(
      reason:
          'Velopack is only supported on Linux, Windows, and macOS desktop.',
    );
  }

  try {
    return using((arena) {
      final opened = _tryOpenManager(
        arena,
        source: source,
        options: options,
        locator: locator,
      );
      if (opened.manager == null) {
        return VelopackInstallationStatus.notInstalled(reason: opened.error);
      }

      final manager = opened.manager!;
      try {
        final appId = _readSizedString(
          (buf, size) => c.vpkc_get_app_id(manager, buf, size),
        );
        final currentVersion = _readSizedString(
          (buf, size) => c.vpkc_get_current_version(manager, buf, size),
        );
        final isPortable = c.vpkc_is_portable(manager);

        VelopackAsset? pendingAsset;
        final outAsset = arena<ffi.Pointer<c.vpkc_asset_t>>();
        outAsset.value = ffi.nullptr;
        if (c.vpkc_update_pending_restart(manager, outAsset) &&
            outAsset.value != ffi.nullptr) {
          try {
            pendingAsset = _readAsset(outAsset.value);
          } finally {
            c.vpkc_free_asset(outAsset.value);
          }
        }

        return VelopackInstallationStatus.installed(
          appId: appId,
          currentVersion: currentVersion,
          isPortable: isPortable,
          pendingRestartAsset: pendingAsset,
        );
      } finally {
        c.vpkc_free_update_manager(manager);
        if (opened.source != ffi.nullptr) {
          c.vpkc_free_source(opened.source);
        }
      }
    });
  } on ArgumentError catch (error) {
    return VelopackInstallationStatus.unsupported(
      reason: 'Velopack native library is unavailable: $error',
    );
  }
}

VelopackUpdateCheckResult _checkForUpdatesSync({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
}) {
  _ensureDesktopSupported();
  return _withManager(
    source: source,
    options: options,
    locator: locator,
    action: _checkOnOpenManager,
  );
}

VelopackUpdateCheckResult _checkOnOpenManager(
  Arena arena,
  ffi.Pointer<c.vpkc_update_manager_t> manager,
) {
  final outUpdate = arena<ffi.Pointer<c.vpkc_update_info_t>>();
  outUpdate.value = ffi.nullptr;
  final rawStatus = c.vpkc_check_for_updates(manager, outUpdate);
  final status = c.vpkc_update_check_t.fromValue(rawStatus);
  switch (status) {
    case c.vpkc_update_check_t.UPDATE_AVAILABLE:
      if (outUpdate.value == ffi.nullptr) {
        throw const VelopackException(
          'Velopack reported an available update without update metadata.',
        );
      }
      try {
        return VelopackUpdateCheckResult(
          status: VelopackUpdateCheckStatus.updateAvailable,
          updateInfo: _readUpdateInfo(outUpdate.value),
        );
      } finally {
        c.vpkc_free_update_info(outUpdate.value);
      }
    case c.vpkc_update_check_t.NO_UPDATE_AVAILABLE:
      return const VelopackUpdateCheckResult(
        status: VelopackUpdateCheckStatus.noUpdateAvailable,
      );
    case c.vpkc_update_check_t.REMOTE_IS_EMPTY:
      return const VelopackUpdateCheckResult(
        status: VelopackUpdateCheckStatus.remoteIsEmpty,
      );
    case c.vpkc_update_check_t.UPDATE_ERROR:
      throw VelopackException(_getLastError());
  }
}

void _downloadUpdatesSync({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
  required VelopackUpdateInfo updateInfo,
  required int progressCallbackAddress,
}) {
  _ensureDesktopSupported();
  _withManager(
    source: source,
    options: options,
    locator: locator,
    action: (arena, manager) {
      // VelopackFlowSource caches filename -> releaseId mappings inside
      // get_release_feed(); prime the fresh native source instance before
      // downloading so standalone downloadUpdates() works transparently.
      if (source is VelopackFlowSource) {
        _checkOnOpenManager(arena, manager);
      }

      final cUpdate = _allocUpdateInfo(arena, updateInfo);
      final progressPtr = progressCallbackAddress == 0
          ? ffi.nullptr
                .cast<ffi.NativeFunction<c.vpkc_progress_callback_tFunction>>()
          : ffi.Pointer<
              ffi.NativeFunction<c.vpkc_progress_callback_tFunction>
            >.fromAddress(progressCallbackAddress);
      final ok = c.vpkc_download_updates(
        manager,
        cUpdate,
        progressPtr,
        ffi.nullptr,
      );
      if (!ok) {
        throw VelopackException(_getLastError());
      }
    },
  );
}

VelopackUpdateInfo? _checkAndDownloadUpdatesSync({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
  required int progressCallbackAddress,
}) {
  _ensureDesktopSupported();
  return _withManager(
    source: source,
    options: options,
    locator: locator,
    action: (arena, manager) {
      final outUpdate = arena<ffi.Pointer<c.vpkc_update_info_t>>();
      outUpdate.value = ffi.nullptr;
      final rawStatus = c.vpkc_check_for_updates(manager, outUpdate);
      final status = c.vpkc_update_check_t.fromValue(rawStatus);
      switch (status) {
        case c.vpkc_update_check_t.UPDATE_AVAILABLE:
          if (outUpdate.value == ffi.nullptr) {
            throw const VelopackException(
              'Velopack reported an available update without update metadata.',
            );
          }
          try {
            final updateInfo = _readUpdateInfo(outUpdate.value);
            final progressPtr = progressCallbackAddress == 0
                ? ffi.nullptr
                      .cast<
                        ffi.NativeFunction<c.vpkc_progress_callback_tFunction>
                      >()
                : ffi.Pointer<
                    ffi.NativeFunction<c.vpkc_progress_callback_tFunction>
                  >.fromAddress(progressCallbackAddress);
            final ok = c.vpkc_download_updates(
              manager,
              outUpdate.value,
              progressPtr,
              ffi.nullptr,
            );
            if (!ok) {
              throw VelopackException(_getLastError());
            }
            return updateInfo;
          } finally {
            c.vpkc_free_update_info(outUpdate.value);
          }
        case c.vpkc_update_check_t.NO_UPDATE_AVAILABLE:
        case c.vpkc_update_check_t.REMOTE_IS_EMPTY:
          return null;
        case c.vpkc_update_check_t.UPDATE_ERROR:
          throw VelopackException(_getLastError());
      }
    },
  );
}

void _waitExitThenApplyUpdatesSync({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
  required VelopackAsset asset,
  required bool silent,
  required bool restart,
  required List<String> restartArgs,
}) {
  _ensureDesktopSupported();
  _withManager(
    source: source,
    options: options,
    locator: locator,
    action: (arena, manager) {
      final cAsset = _allocAsset(arena, asset);
      final ffi.Pointer<ffi.Pointer<ffi.Char>> cArgs;
      if (restartArgs.isEmpty) {
        cArgs = ffi.nullptr;
      } else {
        cArgs = arena<ffi.Pointer<ffi.Char>>(restartArgs.length);
        for (var i = 0; i < restartArgs.length; i++) {
          cArgs[i] = restartArgs[i].toNativeUtf8(allocator: arena).cast();
        }
      }
      final ok = c.vpkc_wait_exit_then_apply_updates(
        manager,
        cAsset,
        silent,
        restart,
        cArgs,
        restartArgs.length,
      );
      if (!ok) {
        throw VelopackException(_getLastError());
      }
    },
  );
}

T _withManager<T>({
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
  required T Function(Arena arena, ffi.Pointer<c.vpkc_update_manager_t> manager)
  action,
}) {
  try {
    return using((arena) {
      final opened = _tryOpenManager(
        arena,
        source: source,
        options: options,
        locator: locator,
      );
      if (opened.manager == null) {
        throw VelopackException(
          opened.error ?? 'Could not create UpdateManager.',
        );
      }
      try {
        return action(arena, opened.manager!);
      } finally {
        c.vpkc_free_update_manager(opened.manager!);
        if (opened.source != ffi.nullptr) {
          c.vpkc_free_source(opened.source);
        }
      }
    });
  } on ArgumentError catch (error) {
    throw VelopackException(
      'Velopack native library is unavailable: $error',
      isLibraryUnavailable: true,
    );
  }
}

({
  ffi.Pointer<c.vpkc_update_manager_t>? manager,
  ffi.Pointer<c.vpkc_update_source_t> source,
  String? error,
})
_tryOpenManager(
  Arena arena, {
  required VelopackUpdateSource source,
  required VelopackUpdateOptions? options,
  required VelopackLocatorConfig? locator,
}) {
  final cSource = _createSource(arena, source);
  if (cSource == ffi.nullptr) {
    return (manager: null, source: ffi.nullptr, error: _getLastError());
  }

  final cOptions = options == null
      ? ffi.nullptr
      : _allocUpdateOptions(arena, options);
  final cLocator = locator == null
      ? ffi.nullptr
      : _allocLocatorConfig(arena, locator);
  final outManager = arena<ffi.Pointer<c.vpkc_update_manager_t>>();
  outManager.value = ffi.nullptr;

  final ok = c.vpkc_new_update_manager_with_source(
    cSource,
    cOptions,
    cLocator,
    outManager,
  );
  if (!ok || outManager.value == ffi.nullptr) {
    final error = _getLastError();
    c.vpkc_free_source(cSource);
    return (manager: null, source: ffi.nullptr, error: error);
  }

  return (manager: outManager.value, source: cSource, error: null);
}

ffi.Pointer<c.vpkc_update_source_t> _createSource(
  Arena arena,
  VelopackUpdateSource source,
) {
  switch (source) {
    case VelopackGitHubSource():
      final repoUrl = source.repoUrl
          .trim()
          .toNativeUtf8(allocator: arena)
          .cast<ffi.Char>();
      final token = source.accessToken == null || source.accessToken!.isEmpty
          ? ffi.nullptr.cast<ffi.Char>()
          : source.accessToken!.toNativeUtf8(allocator: arena).cast<ffi.Char>();
      return c.vpkc_new_source_github(repoUrl, token, source.prerelease);
    case VelopackGitLabSource():
      final repoUrl = source.repoUrl
          .trim()
          .toNativeUtf8(allocator: arena)
          .cast<ffi.Char>();
      final token = source.accessToken == null || source.accessToken!.isEmpty
          ? ffi.nullptr.cast<ffi.Char>()
          : source.accessToken!.toNativeUtf8(allocator: arena).cast<ffi.Char>();
      return c.vpkc_new_source_gitlab(repoUrl, token, source.prerelease);
    case VelopackGiteaSource():
      final repoUrl = source.repoUrl
          .trim()
          .toNativeUtf8(allocator: arena)
          .cast<ffi.Char>();
      final token = source.accessToken == null || source.accessToken!.isEmpty
          ? ffi.nullptr.cast<ffi.Char>()
          : source.accessToken!.toNativeUtf8(allocator: arena).cast<ffi.Char>();
      return c.vpkc_new_source_gitea(repoUrl, token, source.prerelease);
    case VelopackFlowSource():
      final baseUri = source.baseUri == null || source.baseUri!.trim().isEmpty
          ? ffi.nullptr.cast<ffi.Char>()
          : source.baseUri!
                .trim()
                .toNativeUtf8(allocator: arena)
                .cast<ffi.Char>();
      return c.vpkc_new_source_velopack_flow(baseUri);
    case VelopackHttpSource():
      final url = source.url
          .trim()
          .toNativeUtf8(allocator: arena)
          .cast<ffi.Char>();
      if (source.timeoutMilliseconds > 0 || source.headers.isNotEmpty) {
        final opts = arena<c.vpkc_http_options_t>();
        if (source.headers.isEmpty) {
          opts.ref.Headers = ffi.nullptr;
          opts.ref.HeadersCount = 0;
        } else {
          final entries = source.headers.entries.toList(growable: false);
          final headerPtrs = arena<ffi.Pointer<c.vpkc_http_header_t>>(
            entries.length,
          );
          for (var i = 0; i < entries.length; i++) {
            final header = arena<c.vpkc_http_header_t>();
            header.ref.Name = entries[i].key
                .toNativeUtf8(allocator: arena)
                .cast();
            header.ref.Value = entries[i].value
                .toNativeUtf8(allocator: arena)
                .cast();
            headerPtrs[i] = header;
          }
          opts.ref.Headers = headerPtrs;
          opts.ref.HeadersCount = entries.length;
        }
        opts.ref.TimeoutMilliseconds = source.timeoutMilliseconds;
        return c.vpkc_new_source_http_url_with_options(url, opts);
      }
      return c.vpkc_new_source_http_url(url);
    case VelopackFileSource():
      final path = source.path.toNativeUtf8(allocator: arena).cast<ffi.Char>();
      return c.vpkc_new_source_file(path);
    case VelopackCustomSource():
      throw const VelopackException(
        'VelopackCustomSource must be bridged through the loopback server.',
      );
  }
}

ffi.Pointer<c.vpkc_update_options_t> _allocUpdateOptions(
  Arena arena,
  VelopackUpdateOptions options,
) {
  final ptr = arena<c.vpkc_update_options_t>();
  ptr.ref.AllowVersionDowngrade = options.allowVersionDowngrade;
  ptr.ref.ExplicitChannel = options.explicitChannel == null
      ? ffi.nullptr
      : options.explicitChannel!.toNativeUtf8(allocator: arena).cast();
  ptr.ref.MaximumDeltasBeforeFallback = options.maximumDeltasBeforeFallback;
  return ptr;
}

ffi.Pointer<c.vpkc_locator_config_t> _allocLocatorConfig(
  Arena arena,
  VelopackLocatorConfig locator,
) {
  final ptr = arena<c.vpkc_locator_config_t>();
  ptr.ref.RootAppDir = locator.rootAppDir.toNativeUtf8(allocator: arena).cast();
  ptr.ref.UpdateExePath = locator.updateExePath
      .toNativeUtf8(allocator: arena)
      .cast();
  ptr.ref.PackagesDir = locator.packagesDir
      .toNativeUtf8(allocator: arena)
      .cast();
  ptr.ref.ManifestPath = locator.manifestPath
      .toNativeUtf8(allocator: arena)
      .cast();
  ptr.ref.CurrentBinaryDir = locator.currentBinaryDir
      .toNativeUtf8(allocator: arena)
      .cast();
  ptr.ref.IsPortable = locator.isPortable;
  return ptr;
}

ffi.Pointer<c.vpkc_asset_t> _allocAsset(Arena arena, VelopackAsset asset) {
  final ptr = arena<c.vpkc_asset_t>();
  ptr.ref.PackageId = asset.packageId.toNativeUtf8(allocator: arena).cast();
  ptr.ref.Version = asset.version.toNativeUtf8(allocator: arena).cast();
  ptr.ref.Type = asset.type.toNativeUtf8(allocator: arena).cast();
  ptr.ref.FileName = asset.fileName.toNativeUtf8(allocator: arena).cast();
  ptr.ref.SHA1 = asset.sha1.toNativeUtf8(allocator: arena).cast();
  ptr.ref.SHA256 = asset.sha256.toNativeUtf8(allocator: arena).cast();
  ptr.ref.Size = asset.size;
  ptr.ref.NotesMarkdown = asset.notesMarkdown
      .toNativeUtf8(allocator: arena)
      .cast();
  ptr.ref.NotesHtml = asset.notesHtml.toNativeUtf8(allocator: arena).cast();
  return ptr;
}

ffi.Pointer<c.vpkc_update_info_t> _allocUpdateInfo(
  Arena arena,
  VelopackUpdateInfo info,
) {
  final ptr = arena<c.vpkc_update_info_t>();
  ptr.ref.TargetFullRelease = _allocAsset(arena, info.targetFullRelease);
  ptr.ref.BaseRelease = info.baseRelease == null
      ? ffi.nullptr
      : _allocAsset(arena, info.baseRelease!);
  if (info.deltasToTarget.isEmpty) {
    ptr.ref.DeltasToTarget = ffi.nullptr;
    ptr.ref.DeltasToTargetCount = 0;
  } else {
    final deltas = arena<ffi.Pointer<c.vpkc_asset_t>>(
      info.deltasToTarget.length,
    );
    for (var i = 0; i < info.deltasToTarget.length; i++) {
      deltas[i] = _allocAsset(arena, info.deltasToTarget[i]);
    }
    ptr.ref.DeltasToTarget = deltas;
    ptr.ref.DeltasToTargetCount = info.deltasToTarget.length;
  }
  ptr.ref.IsDowngrade = info.isDowngrade;
  return ptr;
}

VelopackAsset _readAsset(ffi.Pointer<c.vpkc_asset_t> ptr) {
  final ref = ptr.ref;
  return VelopackAsset(
    packageId: _readCString(ref.PackageId),
    version: _readCString(ref.Version),
    type: _readCString(ref.Type),
    fileName: _readCString(ref.FileName),
    sha1: _readCString(ref.SHA1),
    sha256: _readCString(ref.SHA256),
    size: ref.Size,
    notesMarkdown: _readCString(ref.NotesMarkdown),
    notesHtml: _readCString(ref.NotesHtml),
  );
}

VelopackUpdateInfo _readUpdateInfo(ffi.Pointer<c.vpkc_update_info_t> ptr) {
  final ref = ptr.ref;
  if (ref.TargetFullRelease == ffi.nullptr) {
    throw const VelopackException(
      'Velopack update info is missing TargetFullRelease.',
    );
  }
  final deltas = <VelopackAsset>[];
  if (ref.DeltasToTarget != ffi.nullptr && ref.DeltasToTargetCount > 0) {
    for (var i = 0; i < ref.DeltasToTargetCount; i++) {
      final deltaPtr = ref.DeltasToTarget[i];
      if (deltaPtr != ffi.nullptr) {
        deltas.add(_readAsset(deltaPtr));
      }
    }
  }
  return VelopackUpdateInfo(
    targetFullRelease: _readAsset(ref.TargetFullRelease),
    baseRelease: ref.BaseRelease == ffi.nullptr
        ? null
        : _readAsset(ref.BaseRelease),
    deltasToTarget: deltas,
    isDowngrade: ref.IsDowngrade,
  );
}

String _readCString(ffi.Pointer<ffi.Char> ptr) {
  if (ptr == ffi.nullptr) return '';
  return ptr.cast<Utf8>().toDartString();
}

String _readSizedString(int Function(ffi.Pointer<ffi.Char>, int) read) {
  final needed = read(ffi.nullptr, 0);
  if (needed <= 0) return '';
  return using((arena) {
    // velopack_libc 1.2.161's return_cstr writes a trailing NUL at
    // buf[min(c_buf, len_with_nul)], which is 1 byte past c_buf when
    // c_buf >= len_with_nul. Always over-allocate by +2 bytes beyond c_buf.
    final capacity = needed + 1;
    final buf = arena<ffi.Char>(capacity + 2);
    read(buf, capacity);
    return buf.cast<Utf8>().toDartString();
  });
}

String _getLastError() {
  final message = _readSizedString(
    (buf, size) => c.vpkc_get_last_error(buf, size),
  ).trim();
  return message.isEmpty ? 'Unknown Velopack error.' : message;
}
