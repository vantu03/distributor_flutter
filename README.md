# distributor_flutter

Standalone Flutter desktop plugin for app distribution and auto-updates powered by the official **Velopack C API** (`velopack_libc`, pinned in [`VELOPACK_SDK.json`](VELOPACK_SDK.json)) via Dart FFI (`ffigen`) and Dart Native Assets (`hook/build.dart`).

## Features

- **Single Flutter package (`distributor_flutter`)**: One dependency provides both Dart FFI bindings (`package:distributor_flutter/distributor_flutter.dart`) and automatic desktop native startup hooks.
- **Dart Native Assets build hook (`hook/build.dart`)**: Automatically downloads, SHA-256 verifies, caches, and bundles official prebuilt `velopack_libc` for Linux (`x64`/`arm64`), Windows (`x64`/`arm64`/`x86`), and macOS (`arm64`/`x64`). Emits zero assets on Android, iOS, and Web.
- **Automatic pre-GUI startup hooks (`linux/`, `windows/`, `macos/`)**: Automatically invokes `vpkc_app_run(NULL)` before `main()` / `wWinMain()` / `NSApplicationMain` without editing the host app's `CMakeLists.txt`, Xcode project, or native entrypoints.
- **Zero extra dev toolchain**: Normal Flutter developer machines do **not** require `.NET SDK` or `vpk` CLI.

## Usage

Add a single Git dependency in your Flutter app's `pubspec.yaml`:

```yaml
dependencies:
  distributor_flutter:
    git:
      url: https://github.com/vantu03/distributor_flutter.git
      ref: <commit-or-tag>
```

Import and use:

```dart
import 'package:distributor_flutter/distributor_flutter.dart';

final client = VelopackClient(
  source: VelopackUpdateSource.parse('https://github.com/owner/releases-repo'),
);
final status = await client.inspect();
```

## Testing & Regenerating Bindings

```bash
flutter pub get
dart run ffigen --config ffigen.yaml
flutter analyze
flutter test
```
