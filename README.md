# distributor_flutter

Cross-platform app distribution and Velopack auto-updates for Flutter.

- **Desktop (Windows, macOS, Linux):** In-app auto-updates backed by the
  official prebuilt **Velopack C API (`velopack_libc 1.2.161`)** via `dart:ffi`
  (`ffigen`) and **Dart Native Assets** (`hook/build.dart`). No Rust, Cargo,
  .NET SDK, or `vpk` CLI is required on developer or end-user machines to build
  or run your Flutter app.
- **Mobile & Web (iOS, Android, Web, and Desktop fallback):** Unified
  cross-platform update checking and store/download handoff via
  `AppDistributor`, supporting Apple App Store (iTunes Lookup API), Google Play
  Store (`storeUri`, `market://` deep links, JSON manifests), and external
  download URLs.

## Install

```sh
flutter pub add distributor_flutter
```

Requires Flutter `3.50.1+` and Dart `3.14.0+`. Desktop native assets bundle
`velopack_libc` for Windows (`x64`, `arm64`, plus `x86` recognition for Dart
tooling), macOS (`x64`, `arm64`), and Linux glibc (`x64`, `arm64`). Android,
iOS, and Web emit zero desktop binaries and use `AppDistributor` cleanly.

## Desktop Auto-Updates (Velopack)

### Check, stream download progress, and apply gracefully

```dart
import 'package:distributor_flutter/distributor_flutter.dart';

final client = const VelopackClient(
  source: VelopackGitHubSource(repoUrl: 'https://github.com/owner/app'),
);

Future<void> updateApp() async {
  final installation = await client.inspect();
  if (!installation.isInstalled) return;

  final check = await client.checkForUpdates();
  final update = check.updateInfo;
  if (update == null) return;

  await for (final progress in client.downloadUpdatesStream(update)) {
    // Streams real-time 0..100 download progress.
    print('Downloading: $progress%');
  }

  // onBeforeExit runs BEFORE launching the updater so the app can flush state,
  // close windows, or let the user cancel unsaved work.
  await client.applyUpdatesAndRestart(
    update.targetFullRelease,
    onBeforeExit: () async {
      await saveAllPendingWork();
      return true;
    },
  );
}
```

Additional convenience APIs on `VelopackClient`:

- `isUpdateAvailable({options})` — returns `Future<bool>`.
- `checkAndDownloadUpdates({onProgress, options})` — checks and downloads in a
  single session, returning `VelopackUpdateInfo?`.
- `downloadUpdates(updateInfo, {onProgress, options})` — callback-based
  real-time progress (`0..100`).
- `downloadUpdatesStream(updateInfo, {options})` — `Stream<int>` progress
  suitable for `StreamBuilder`.
- `waitExitThenApplyUpdates(asset, {silent, restart, restartArgs, options})` —
  schedules the updater without exiting the process.
- `applyUpdatesAndRestart(...)` / `applyUpdatesAndExit(...)` — awaits
  `onBeforeExit`, schedules the updater, and calls `onExit` (or `exit(0)` when
  `exitProcess` is `true`).
- Per-call `VelopackUpdateOptions` override (`explicitChannel`,
  `allowVersionDowngrade`, `maximumDeltasBeforeFallback`) on every operation,
  plus `client.copyWith(...)`.

### Supported Velopack Update Sources

| Source | Usage |
|---|---|
| `VelopackGitHubSource` | GitHub & GitHub Enterprise Releases (optional `accessToken`, `prerelease`) |
| `VelopackGitLabSource` | GitLab API v4 Releases (`VelopackGitLabSource.project(...)` helper, `PRIVATE-TOKEN`, `prerelease`) |
| `VelopackGiteaSource` | Gitea Releases (optional `accessToken`, `prerelease`) |
| `VelopackFlowSource` | Hosted Velopack Flow (`https://api.velopack.io/` or custom `baseUri`) |
| `VelopackHttpSource` | Static HTTP/HTTPS feeds with custom `headers`, `timeoutMilliseconds`, and `VelopackHttpSource.bearer(...)` |
| `VelopackFileSource` | Local directory feeds for offline/testing workflows |
| `VelopackCustomSource` | Async Dart callbacks (`fetchReleaseFeed`, `downloadAsset`) bridged safely on the caller's isolate |

`VelopackUpdateSource.parse(urlOrPath)` automatically selects GitHub, GitLab,
Gitea, HTTP, or local directory sources.

## Startup Lifecycle & Diagnostic Logging

On Windows, macOS, and Linux, the native Flutter desktop plugin executes
`vpkc_app_run` **before `main()` and before GUI initialization**, so installer,
update, and uninstall hooks complete quickly without flashing a window.

Because `vpkc_app_run` consumes and clears Velopack's `VELOPACK_FIRSTRUN` and
`VELOPACK_RESTART` environment variables before the Dart VM boots, the native
plugin captures those events and startup logs in C/C++ so Dart code can read
them safely after startup:

```dart
final startup = VelopackApp.startupEvents;
if (startup.isFirstRun) {
  print('Welcome to ${startup.firstRunVersion}!');
}
if (startup.isRestartedAfterUpdate) {
  print('Updated to ${startup.restartedVersion}!');
}

// Subscribe to both native velopack_libc logs (including pre-GUI startup logs)
// and Dart client diagnostics.
final sub = VelopackLogger.stream.listen((entry) {
  print(entry);
});
```

Environment controls for the automatic native startup hook:

- `VELOPACK_DISABLE_AUTO_APPLY=1` — disables automatic application of staged
  updates on startup while keeping the pre-GUI hook active.
- `VELOPACK_DISABLE_AUTO_HOOK=1` — disables the automatic pre-GUI hook so
  custom entrypoints or tests can invoke `VelopackApp.run(VelopackAppOptions(...))`
  (or `runVelopackAppHook(...)`) manually from Dart.

## Cross-Platform Distribution (Mobile, Web, External URL)

Use `AppDistributor` to coordinate updates across desktop and mobile in one
place without requiring native mobile store SDKs:

```dart
final distributor = AppDistributor(
  currentVersion: '1.2.0',
  desktop: const VelopackClient(
    source: VelopackGitHubSource(repoUrl: 'https://github.com/owner/app'),
  ),
  ios: const AppStoreSource(
    bundleId: 'com.example.app',
    countryCode: 'us',
  ),
  android: const GooglePlaySource(
    packageName: 'com.example.app',
    manifestUrl: 'https://example.com/releases.json',
  ),
  fallback: const ExternalUrlSource(
    downloadUrl: 'https://example.com/downloads',
    manifestUrl: 'https://example.com/releases.json',
  ),
  // Optional: pass url_launcher's launchUrl on mobile/web.
  urlOpener: (uri) => launchExternalUri(uri),
);

final result = await distributor.checkForUpdates();
if (result.hasUpdate) {
  if (result.deliveryMode == AppUpdateDeliveryMode.inAppVelopack) {
    // Download & apply with distributor.desktop!
  } else {
    await distributor.openUpdateAction(result);
  }
}
```

- **`AppStoreSource`**: Queries Apple's official iTunes Lookup API and compares
  versions with `AppVersion` (SemVer 2.0.0).
- **`GooglePlaySource`**: Produces canonical `https://play.google.com/...` and
  `market://...` URIs, with reliable version checks via a hosted JSON manifest
  (`manifestUrl`) or custom `releaseResolver` (avoiding brittle Play Store HTML
  scraping).
- **`ExternalUrlSource`**: Supports flat or platform-keyed JSON manifests,
  custom `releaseResolver`, or direct manual download links across all
  platforms.

## Build, Offline SDK Override, and Packaging

The first desktop build downloads Velopack C SDK `1.2.161` pinned in
[`VELOPACK_SDK.json`](VELOPACK_SDK.json), verifies SHA-256 hashes of both the
archive and target binary, and bundles it as a Dart Native Asset (thinning and
ad-hoc signing the universal macOS dylib per target architecture).

For offline builds, extract the pinned SDK ZIP into a trusted directory with
`lib/` and `include/`, then configure `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    distributor_flutter:
      sdk_dir: /path/to/extracted/velopack-sdk
```

To package desktop installers and update feeds in your application release
pipeline, use the [Velopack CLI (`vpk`)](https://docs.velopack.io/). Retain
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) when distributing the native
library.

## Example Application

A complete Material 3 Flutter desktop example app is included under
[`example/`](example/lib/main.dart):

```sh
cd example
flutter pub get
flutter run -d linux   # or macos / windows
```

A minimal pure-Dart CLI sample is also available at
[`example/main.dart`](example/main.dart):

```sh
dart run example/main.dart https://github.com/owner/app
```

## Migrating from 0.3.x to 0.4.0

`0.4.0` is fully backward compatible with `0.3.x`:

- All existing `VelopackClient`, `VelopackUpdateSource`, `VelopackAsset`,
  `VelopackUpdateInfo`, `VelopackUpdateOptions`, `VelopackLocatorConfig`,
  `VelopackInstallationStatus`, `VelopackException`, and `runVelopackAppHook()`
  APIs remain unchanged.
- New features are purely additive (`downloadUpdatesStream`,
  `checkAndDownloadUpdates`, `isUpdateAvailable`, `applyUpdatesAndRestart`,
  `applyUpdatesAndExit`, per-call `options`, `VelopackHttpSource.headers`,
  GitLab/Gitea/Flow/Custom sources, `VelopackApp`, `VelopackLogger`, and
  `AppDistributor`).

## Develop & Verify

```sh
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
```

See [`RELEASING.md`](https://github.com/vantu03/distributor_flutter/blob/main/RELEASING.md)
for the manual Dart CLI release procedure.
