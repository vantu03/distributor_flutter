# Release distributor_flutter

Run `flutter pub publish --dry-run` from a clean checkout after the Verify
workflow passes. The initial release is `0.3.1`. A package owner must publish
it once with `flutter pub publish` and complete the Google sign-in requested
by the CLI.

After publication, open the [pub.dev Admin tab](https://pub.dev/packages/distributor_flutter/admin)
with the same Google account or an authorized publisher admin. Under
**Automated publishing**, choose **Enable publishing from GitHub Actions**.
Enter `vantu03/distributor_flutter` as the repository and `v{{version}}` as
the tag pattern, then save. GitHub Actions uses OIDC for authentication.

For subsequent releases, update the version in `pubspec.yaml` and the macOS
podspec, update the changelog, and merge to `main`. Create the GitHub Release
with a new tag matching that version, such as `v0.3.2`. GitHub Actions checks
the tag, verifies each desktop target, and then publishes the package. A tag
that is already listed on pub.dev fails the release check. See the
[automated publishing documentation](https://dart.dev/tools/pub/automated-publishing).

For a consumer currently pinned to a Git commit, wait for the hosted version
to be available. Install it in a clean sample with
`flutter pub add distributor_flutter:^0.3.1` and verify that the desktop
bundle loads the Velopack library. Then replace the consumer's Git dependency
with the hosted version, resolve dependencies again, and run its desktop
build and installer pipeline. Verify an installed app can check, download,
and apply a subsequent release before changing production distribution.
