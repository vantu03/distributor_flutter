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
