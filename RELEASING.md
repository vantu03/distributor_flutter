# Releasing `distributor_flutter`

`distributor_flutter` is published manually to pub.dev using the Dart SDK CLI.
GitHub is used strictly for source control, commit history, and version tags
(no GitHub Actions, OIDC, or automated pub.dev publishing workflows).

## 1. Pre-release Checklist

1. Confirm `pubspec.yaml` and `macos/distributor_flutter.podspec` carry the exact
   target version (for example `0.4.0`).
2. Confirm `CHANGELOG.md` documents the release under the matching version
   heading, and `README.md` matches the public API.
3. Run formatting, analysis, unit/FFI tests, example checks, and `pana` from a
   clean checkout:

```sh
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test --reporter=expanded

cd example
flutter pub get
flutter analyze
flutter test --reporter=expanded
flutter build linux --debug
cd ..

export FLUTTER_ROOT="$HOME/snap/flutter/common/flutter"
"$FLUTTER_ROOT/bin/cache/dart-sdk/bin/dart" pub global run pana --flutter-sdk "$FLUTTER_ROOT" --no-warning .
```

## 2. Dry-Run Package Validation

Use the Dart binary bundled with Flutter directly (avoiding interactive prompt
hangs that can occur with `flutter pub publish`):

```sh
export FLUTTER_ROOT="$HOME/snap/flutter/common/flutter"
"$FLUTTER_ROOT/bin/cache/dart-sdk/bin/dart" pub publish --dry-run
```

Verify zero warnings and confirm the file list excludes build outputs, IDE
files, and `RELEASING.md`.

## 3. Commit and Tag on GitHub

```sh
git status
git add -A
git commit -m "chore: release distributor_flutter 0.4.0"
git tag v0.4.0
git push origin main --tags
```

## 4. Publish to pub.dev

Run the manual publish command and confirm interactively when prompted:

```sh
export FLUTTER_ROOT="$HOME/snap/flutter/common/flutter"
"$FLUTTER_ROOT/bin/cache/dart-sdk/bin/dart" pub publish
```

## 5. Post-Publish Verification

After the new version is live on pub.dev:

1. Add `distributor_flutter: ^0.4.0` to a clean consumer project and verify
   `flutter pub get`, `flutter analyze`, and desktop bundling.
2. Update consuming applications (such as MiniCut) to the hosted version and
   run their verification suite.
