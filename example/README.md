# distributor_flutter Example

Material 3 Flutter desktop example demonstrating `distributor_flutter`:

- Installation inspection (`Installed Mode` vs `Developer Mode`)
- Pre-GUI startup lifecycle detection (`firstRun`, `restartedAfterUpdate`)
- Update sources (GitHub, GitLab, Gitea, HTTP with custom headers/Bearer auth,
  Velopack Flow, and local directories)
- Per-call channel and downgrade options
- Real-time download progress via `downloadUpdatesStream`
- Graceful `applyUpdatesAndRestart` and `applyUpdatesAndExit` with `onBeforeExit`
- Live native and Dart diagnostic logs via `VelopackLogger`

## Run the Flutter desktop app

```sh
cd example
flutter pub get
flutter run -d linux   # or macos / windows
```

## Run the minimal CLI sample

From the package root:

```sh
dart run example/main.dart https://github.com/owner/app
```
