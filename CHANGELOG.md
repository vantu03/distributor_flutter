## 0.4.0

- **Expanded Velopack Client APIs (100% backward compatible with `0.3.x`):**
  - Added `isUpdateAvailable()`, `checkAndDownloadUpdates()`, real-time
    `downloadUpdatesStream()` (`Stream<int>`), `applyUpdatesAndRestart()`,
    `applyUpdatesAndExit()`, `VelopackClient.copyWith()`, and
    `VelopackUpdateOptions.copyWith()`.
  - Added per-call `VelopackUpdateOptions` overrides across all `VelopackClient`
    operations.
  - Guaranteed graceful shutdown via `onBeforeExit` (awaited before launching
    the Velopack updater, allowing apps to save state or cancel) and optional
    `onExit` / `exitProcess`.
- **Expanded Update Sources & HTTP Options:**
  - Added `VelopackHttpSource.headers` and `VelopackHttpSource.bearer(...)`.
  - Added `VelopackGitLabSource` (including `VelopackGitLabSource.project(...)`),
    `VelopackGiteaSource`, `VelopackFlowSource` (with transparent release-ID
    priming for standalone downloads), and `VelopackCustomSource` (safe async
    Dart callbacks bridged over an ephemeral authenticated loopback server).
  - Updated `VelopackUpdateSource.parse(...)` to recognize GitLab and Gitea URLs
    and forward HTTP headers/timeouts.
- **Native Lifecycle Capture & Thread-Safe Logging:**
  - Upgraded native pre-GUI startup hooks on Linux, Windows, and macOS to
    capture `firstRun`, `restarted`, and startup logs before the Dart VM starts
    and support `VELOPACK_DISABLE_AUTO_APPLY`.
  - Added `VelopackApp` (`startupEvents`, manual `run(VelopackAppOptions)`) and
    `VelopackLogger` (`stream`, `setListener`, `recentEntries`, thread-safe C
    log trampoline with ring-buffer startup replay).
- **FFI Safety & Reliability:**
  - Added pre-FFI URL and HTTP header validation to prevent Rust panics across
    `extern "C"` on invalid inputs.
  - Added an in-process concurrency guard for overlapping downloads
    (`VelopackException.isOperationInProgress`).
  - Added safe POSIX `EINTR` timeout fallback for `velopack_libc 1.2.161` under
    Dart VM profiler signals.
  - Hardened `NativeCallable.listener` progress delivery for monotonic 0–100
    reporting and safe early stream cancellation.
- **Cross-Platform Distribution (Mobile, Web, External URL):**
  - Added `AppDistributor`, `AppVersion`, `AppStoreSource` (Apple iTunes Lookup
    API), `GooglePlaySource` (`storeUri`, `marketUri`, JSON manifest / resolver),
    and `ExternalUrlSource`.
  - Declared Android, iOS (`dartPluginClass`), and Web plugin platforms
    alongside Linux, macOS, and Windows.
- **Example App, Tests & Release Workflow:**
  - Added a complete Material 3 Flutter desktop example application under
    `example/`.
  - Expanded unit and live `velopack_libc` FFI integration tests (41 root tests
    plus example widget test).
  - Updated `RELEASING.md` for manual Dart CLI publishing.

## 0.3.1

- Prepare the desktop plugin for its first pub.dev release.
- Verify the Velopack SDK archive and the selected native library against pinned
  SHA-256 values. Repair invalid default cache entries and report missing or
  modified files in explicit offline SDK overrides.
- Link the Windows startup hook into the Flutter runner and load Velopack from
  the application bundle.
- Document desktop support, application packaging, and the update API.

## 0.3.0

- Consolidate the Flutter desktop plugin and Velopack C bindings into one package.
- Bundle Velopack 1.2.161 through Dart Native Assets on Windows, macOS, and Linux.
- Stage the matching slice of the universal macOS library for each target.
