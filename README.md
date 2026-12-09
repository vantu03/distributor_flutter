# distributor_flutter

Add Velopack auto-updates to Flutter desktop apps on Windows, macOS, and Linux.
The plugin uses the official Velopack C API through Dart FFI. It supports GitHub
releases, HTTP feeds, and local directories, and exposes the installed version,
update availability, download progress, and restart-to-install operations.

## Install

```sh
flutter pub add distributor_flutter
```

Use Flutter 3.50.1 or later with Dart 3.14 or later. The desktop targets are
Windows x64 and Arm64, macOS x64 and Arm64, and Linux x64 and Arm64 with glibc.
The hook also recognizes the upstream Windows x86 library for Dart tooling
that targets Win32. Other platforms report that auto-updates are unavailable.

## Check for updates

```dart
import 'package:distributor_flutter/distributor_flutter.dart';

Future<VelopackUpdateInfo?> findUpdate(VelopackClient client) async {
  final installation = await client.inspect();
  if (!installation.isInstalled) return null;

  final result = await client.checkForUpdates();
  return result.updateInfo;
}

const client = VelopackClient(
  source: VelopackGitHubSource(repoUrl: 'https://github.com/owner/app'),
);
```

Pass the update info to `downloadUpdates` and use its optional `onProgress`
callback to display a percentage. After download, call
`waitExitThenApplyUpdates(update.targetFullRelease)` once the user has agreed
to install, then exit gracefully. Velopack applies the update after exit and
restarts the app by default.

Use `VelopackHttpSource` for a self-hosted feed or `VelopackFileSource` for local
testing. `VelopackUpdateSource.parse` picks a source from a repository URL,
HTTP URL, or filesystem path. From the package checkout, run the
[example](example/main.dart) to inspect the current installation and check a feed.

```sh
dart run example/main.dart https://github.com/owner/app
```

## Build and package your app

The first desktop build downloads Velopack C SDK 1.2.161 as specified in
[`VELOPACK_SDK.json`](VELOPACK_SDK.json). The build hook verifies the archive and
selected binary, then bundles the library as a Dart Native Asset. macOS builds
use the Xcode command-line tools to stage and sign the matching architecture.
Normal Flutter desktop build prerequisites apply. Developers and end users
can use the library without the .NET SDK or the Velopack CLI.

The desktop plugin invokes the Velopack startup hook automatically. Custom
entry points can call `runVelopackAppHook` before initializing the app and set
`VELOPACK_DISABLE_AUTO_HOOK` to select the manual startup path.

An app built with `flutter run` can call `inspect`. A Velopack installation or
an explicit test locator is needed to exercise the full update flow. Use the
[Velopack packaging tools](https://docs.velopack.io/) in your application's
release pipeline to build installers and update packages. Retain the
[third-party notices](THIRD_PARTY_NOTICES.md) when distributing the native library.

For offline builds, extract the exact SDK ZIP into a trusted directory with
`lib/` and `include/`. Configure the SDK path in the consuming project's
`pubspec.yaml`. Relative paths are resolved from that file.

```yaml
hooks:
  user_defines:
    distributor_flutter:
      sdk_dir: /path/to/extracted/velopack-sdk
```

The default cache is namespaced by SDK version under
`%LOCALAPPDATA%/distributor_flutter/sdk` on Windows and
`~/.cache/distributor_flutter/sdk` on Linux and macOS.

## Develop

```sh
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
flutter pub publish --dry-run
```

To regenerate the bindings, install LLVM/libclang and run
`dart run ffigen --config ffigen.yaml`. Update the upstream header, SDK archive
hash, and per-binary hashes together when changing the Velopack version.

Maintainers can follow the [release guide](https://github.com/vantu03/distributor_flutter/blob/main/RELEASING.md)
to set up pub.dev publishing.
