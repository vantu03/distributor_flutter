// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'velopack_bindings.g.dart' as c;
import 'velopack_types.dart';

bool get _isDesktopHost =>
    Platform.isLinux || Platform.isWindows || Platform.isMacOS;

/// Invokes the official Velopack startup hook (`vpkc_app_run(NULL)`).
///
/// For Flutter desktop apps depending on `package:distributor_flutter`, this
/// hook runs automatically before `main()` / GUI initialization. Non-Flutter
/// hosts or custom entrypoints can call [runVelopackAppHook] at startup.
void runVelopackAppHook() {
  if (!_isDesktopHost) return;
  c.vpkc_app_run(ffi.nullptr);
}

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
  Future<VelopackInstallationStatus> inspect() =>
      _runInspectInIsolate(source: source, options: options, locator: locator);

  /// Checks the configured feed for an update to the current installation.
  Future<VelopackUpdateCheckResult> checkForUpdates() =>
      _runCheckInIsolate(source: source, options: options, locator: locator);

  /// Downloads the selected update and optionally reports progress from 0 to 100.
  Future<void> downloadUpdates(
    VelopackUpdateInfo updateInfo, {
    void Function(int progress)? onProgress,
  }) async {
    ffi.NativeCallable<c.vpkc_progress_callback_tFunction>? progressCallable;
    var progressAddress = 0;
    if (onProgress != null) {
      progressCallable =
          ffi.NativeCallable<c.vpkc_progress_callback_tFunction>.listener((
            ffi.Pointer<ffi.Void> _,
            int progress,
          ) {
            onProgress(progress.clamp(0, 100));
          });
      progressAddress = progressCallable.nativeFunction.address;
    }

    try {
      await _runDownloadInIsolate(
        source: source,
        options: options,
        locator: locator,
        updateInfo: updateInfo,
        progressCallbackAddress: progressAddress,
      );
    } finally {
      progressCallable?.close();
    }
  }

  /// Schedules the downloaded asset to be installed after the current process exits.
  Future<void> waitExitThenApplyUpdates(
    VelopackAsset asset, {
    bool silent = false,
    bool restart = true,
    List<String> restartArgs = const [],
  }) => _runApplyInIsolate(
    source: source,
    options: options,
    locator: locator,
    asset: asset,
    silent: silent,
    restart: restart,
    restartArgs: restartArgs,
  );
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
    },
  );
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
          .toNativeUtf8(allocator: arena)
          .cast<ffi.Char>();
      final token = source.accessToken == null || source.accessToken!.isEmpty
          ? ffi.nullptr.cast<ffi.Char>()
          : source.accessToken!.toNativeUtf8(allocator: arena).cast<ffi.Char>();
      return c.vpkc_new_source_github(repoUrl, token, source.prerelease);
    case VelopackHttpSource():
      final url = source.url.toNativeUtf8(allocator: arena).cast<ffi.Char>();
      if (source.timeoutMilliseconds > 0) {
        final opts = arena<c.vpkc_http_options_t>();
        opts.ref.Headers = ffi.nullptr;
        opts.ref.HeadersCount = 0;
        opts.ref.TimeoutMilliseconds = source.timeoutMilliseconds;
        return c.vpkc_new_source_http_url_with_options(url, opts);
      }
      return c.vpkc_new_source_http_url(url);
    case VelopackFileSource():
      final path = source.path.toNativeUtf8(allocator: arena).cast<ffi.Char>();
      return c.vpkc_new_source_file(path);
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
