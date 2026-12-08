# distributor_flutter (Velopack FFI & Desktop Plugin)

Standalone Dart FFI bindings (`ffigen`) and Flutter Desktop integration plugin for the official **Velopack C API** (`velopack_libc`, pinned in [`VELOPACK_SDK.json`](VELOPACK_SDK.json)).

Structured identically to `mc`:

- **`bindings/dart` (`velopack_ffi`)** — Pure Dart package with official `@ffi.Native` bindings (`ffigen`) and a Dart Native Assets build hook (`hook/build.dart`) that automatically downloads, SHA-256 verifies, caches, and bundles `velopack_libc` for Linux (`x64`/`arm64`), Windows (`x64`/`arm64`/`x86`), and macOS (`arm64`/`x64`). Emits zero assets on Android, iOS, and Web.
- **`integrations/flutter` (`velopack_desktop`)** — Flutter desktop plugin (`linux`, `windows`, `macos`) that depends on and re-exports `velopack_ffi`, and automatically invokes `vpkc_app_run(NULL)` before GUI startup (`main()` / `wWinMain()` / `NSApplicationMain`) without modifying the host app's `CMakeLists.txt`, Xcode project, or native `main` files.

Normal developer machines do **not** require `.NET SDK` or `vpk` CLI.

## Usage

### Flutter Desktop App (matching `mc` + `mc_flutter`)

```yaml
dependencies:
  velopack_ffi:
    path: ../../distributor_flutter/bindings/dart
  velopack_desktop:
    path: ../../distributor_flutter/integrations/flutter
```

(Or declare only `velopack_desktop` and import `package:velopack_desktop/velopack_desktop.dart`, which re-exports `package:velopack_ffi/velopack_ffi.dart`.)

### Pure Dart CLI App

Depend only on `bindings/dart` (`velopack_ffi`), call `runVelopackAppHook()` at the start of `main()`, and use `VelopackClient`.

## Testing & Regenerating Bindings

```bash
cd bindings/dart
dart pub get
dart run ffigen --config ffigen.yaml
dart analyze
dart test

cd ../../integrations/flutter
flutter pub get
flutter analyze
```
