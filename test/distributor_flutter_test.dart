@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:distributor_flutter/distributor_flutter.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';

String get _osChannel =>
    Platform.isWindows ? 'win' : (Platform.isMacOS ? 'osx' : 'linux');

final class _TestInstallation {
  _TestInstallation._({
    required this.tempDir,
    required this.appDir,
    required this.packagesDir,
    required this.feedDir,
    required this.updateBin,
    required this.argsLogFile,
    required this.locator,
  });

  final Directory tempDir;
  final Directory appDir;
  final Directory packagesDir;
  final Directory feedDir;
  final File updateBin;
  final File argsLogFile;
  final VelopackLocatorConfig locator;

  static Future<_TestInstallation> create({
    String appId = 'SampleApp',
    String version = '1.0.0',
    String? channel,
  }) async {
    final effectiveChannel = channel ?? _osChannel;
    final tempDir = await Directory.systemTemp.createTemp(
      'distributor_flutter_test_',
    );
    final appDir = Directory('${tempDir.path}/app')..createSync();
    final packagesDir = Directory('${tempDir.path}/packages')..createSync();
    final feedDir = Directory('${tempDir.path}/feed')..createSync();
    final argsLogFile = File('${tempDir.path}/updater_args.txt');

    final File updateBin;
    if (Platform.isWindows) {
      updateBin = File('${tempDir.path}/Update.cmd')
        ..writeAsStringSync('@echo off\r\necho %* > "${argsLogFile.path}"\r\n');
    } else {
      updateBin = File('${tempDir.path}/UpdateNix')
        ..writeAsStringSync(
          '#!/bin/sh\nprintf "%s\\n" "\$@" > "${argsLogFile.path}"\n',
        );
      await Process.run('chmod', ['755', updateBin.path]);
    }

    final manifest = File('${appDir.path}/sq.version')
      ..writeAsStringSync('''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://schemas.microsoft.com/packaging/2010/07/nuspec.xsd">
  <metadata>
    <id>$appId</id>
    <version>$version</version>
    <title>$appId</title>
    <authors>SampleApp</authors>
    <channel>$effectiveChannel</channel>
    <os>$_osChannel</os>
    <machine>x64</machine>
  </metadata>
</package>''');

    final locator = VelopackLocatorConfig(
      rootAppDir: appDir.path,
      updateExePath: updateBin.path,
      packagesDir: packagesDir.path,
      manifestPath: manifest.path,
      currentBinaryDir: appDir.path,
      isPortable: true,
    );

    return _TestInstallation._(
      tempDir: tempDir,
      appDir: appDir,
      packagesDir: packagesDir,
      feedDir: feedDir,
      updateBin: updateBin,
      argsLogFile: argsLogFile,
      locator: locator,
    );
  }

  Future<void> dispose() => tempDir.delete(recursive: true);
}

({Uint8List bytes, Map<String, Object> assetJson, String fileName})
_buildTestNupkg({
  String appId = 'SampleApp',
  required String version,
  String? channel,
  int payloadBytes = 1024,
  String notesMarkdown = 'Bug fixes',
  String notesHtml = '<p>Bug fixes</p>',
}) {
  final effectiveChannel = channel ?? _osChannel;
  final fileName = '$appId-$version-$effectiveChannel-full.nupkg';
  final nuspec =
      '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://schemas.microsoft.com/packaging/2010/07/nuspec.xsd">
  <metadata>
    <id>$appId</id>
    <version>$version</version>
    <title>$appId</title>
    <authors>SampleApp</authors>
    <channel>$effectiveChannel</channel>
    <os>$_osChannel</os>
    <machine>x64</machine>
  </metadata>
</package>''';

  final archive = Archive()
    ..addFile(
      ArchiveFile('$appId.nuspec', nuspec.length, utf8.encode(nuspec))
        ..compress = false,
    );

  // Store an uncompressed payload so large streaming tests produce predictable
  // multi-megabyte .nupkg archives quickly without CPU-heavy deflate work.
  final payload = Uint8List(payloadBytes);
  for (var i = 0; i < payload.length; i++) {
    payload[i] = (i * 31 + 7) & 0xFF;
  }
  archive.addFile(
    ArchiveFile('lib/app/payload.bin', payload.length, payload)
      ..compress = false,
  );

  final encoded = Uint8List.fromList(ZipEncoder().encode(archive)!);
  final sha1Hex = sha1.convert(encoded).toString().toUpperCase();
  final sha256Hex = sha256.convert(encoded).toString().toUpperCase();

  return (
    bytes: encoded,
    fileName: fileName,
    assetJson: {
      'PackageId': appId,
      'Version': version,
      'Type': 'Full',
      'FileName': fileName,
      'SHA1': sha1Hex,
      'SHA256': sha256Hex,
      'Size': encoded.length,
      'NotesMarkdown': notesMarkdown,
      'NotesHTML': notesHtml,
    },
  );
}

void main() {
  group('VelopackClient native FFI (resolved via hook/build.dart)', () {
    test(
      'reports notInstalled cleanly when running outside a Velopack bundle',
      () async {
        const client = VelopackClient(
          source: VelopackGitHubSource(
            repoUrl: 'https://github.com/vantu03/minicut',
          ),
        );
        final status = await client.inspect();
        expect(status.isSupported, isTrue);
        expect(status.isInstalled, isFalse);
        expect(status.unavailableReason, isNotNull);
      },
    );

    test('inspects manifest, checks local FileSource feed, and validates NativeCallable isolate safety', () async {
      final install = await _TestInstallation.create();
      addTearDown(install.dispose);

      final feedFile = File(
        '${install.feedDir.path}/releases.$_osChannel.json',
      );
      feedFile.writeAsStringSync(jsonEncode({'Assets': <Object>[]}));

      final client = VelopackClient(
        source: VelopackFileSource(path: install.feedDir.path),
        locator: install.locator,
      );

      final status = await client.inspect();
      expect(status.isSupported, isTrue);
      expect(status.isInstalled, isTrue);
      expect(status.appId, 'SampleApp');
      expect(status.currentVersion, '1.0.0');
      expect(status.isPortable, isTrue);
      expect(status.pendingRestartAsset, isNull);

      final emptyCheck = await client.checkForUpdates();
      expect(emptyCheck.status, VelopackUpdateCheckStatus.remoteIsEmpty);
      expect(emptyCheck.hasUpdate, isFalse);
      expect(emptyCheck.updateInfo, isNull);
      expect(await client.isUpdateAvailable(), isFalse);

      final pkg = _buildTestNupkg(version: '1.0.1');
      feedFile.writeAsStringSync(
        jsonEncode({
          'Assets': [pkg.assetJson],
        }),
      );

      expect(await client.isUpdateAvailable(), isTrue);
      final availableCheck = await client.checkForUpdates();
      expect(availableCheck.status, VelopackUpdateCheckStatus.updateAvailable);
      expect(availableCheck.hasUpdate, isTrue);
      expect(availableCheck.updateInfo, isNotNull);
      expect(
        availableCheck.updateInfo!.targetFullRelease.packageId,
        'SampleApp',
      );
      expect(availableCheck.updateInfo!.targetFullRelease.version, '1.0.1');
      expect(
        availableCheck.updateInfo!.targetFullRelease.notesMarkdown,
        'Bug fixes',
      );

      // Missing package file triggers a VelopackException while confirming
      // unsendable closures work safely with NativeCallable.listener.
      final unsendablePort = ReceivePort();
      addTearDown(unsendablePort.close);
      final unsendableFuture = Completer<void>().future;
      final observed = <int>[];
      await expectLater(
        () => client.downloadUpdates(
          availableCheck.updateInfo!,
          onProgress: (p) {
            unsendablePort.hashCode;
            unsendableFuture.hashCode;
            observed.add(p);
          },
        ),
        throwsA(
          isA<VelopackException>().having(
            (e) => e.message,
            'message',
            isNot(contains('Illegal argument in isolate message')),
          ),
        ),
      );
    });

    test('supports per-call VelopackUpdateOptions for channel switching and downgrade', () async {
      final install = await _TestInstallation.create(version: '2.0.0');
      addTearDown(install.dispose);

      final betaPkg = _buildTestNupkg(version: '2.1.0-beta.1', channel: 'beta');
      final stablePkg = _buildTestNupkg(version: '1.5.0', channel: 'stable');
      File('${install.feedDir.path}/releases.beta.json').writeAsStringSync(
        jsonEncode({
          'Assets': [betaPkg.assetJson],
        }),
      );
      File('${install.feedDir.path}/releases.stable.json').writeAsStringSync(
        jsonEncode({
          'Assets': [stablePkg.assetJson],
        }),
      );

      final client = VelopackClient(
        source: VelopackFileSource(path: install.feedDir.path),
        locator: install.locator,
      );

      final betaCheck = await client.checkForUpdates(
        options: const VelopackUpdateOptions(explicitChannel: 'beta'),
      );
      expect(betaCheck.hasUpdate, isTrue);
      expect(betaCheck.updateInfo!.targetFullRelease.version, '2.1.0-beta.1');
      expect(betaCheck.updateInfo!.isDowngrade, isFalse);

      final blockedDowngrade = await client.checkForUpdates(
        options: const VelopackUpdateOptions(
          explicitChannel: 'stable',
          allowVersionDowngrade: false,
        ),
      );
      expect(
        blockedDowngrade.status,
        VelopackUpdateCheckStatus.noUpdateAvailable,
      );

      final allowedDowngrade = await client.checkForUpdates(
        options: const VelopackUpdateOptions(
          explicitChannel: 'stable',
          allowVersionDowngrade: true,
        ),
      );
      expect(allowedDowngrade.hasUpdate, isTrue);
      expect(allowedDowngrade.updateInfo!.targetFullRelease.version, '1.5.0');
      expect(allowedDowngrade.updateInfo!.isDowngrade, isTrue);
    });

    test('sends custom HTTP headers and streams real-time download progress before transfer ends', () async {
      final install = await _TestInstallation.create(version: '1.0.0');
      addTearDown(install.dispose);

      // ~6 MiB payload so Velopack's 2 MiB download reader emits multiple
      // progress notifications during transfer.
      final pkg = _buildTestNupkg(
        version: '1.1.0',
        payloadBytes: 6 * 1024 * 1024,
      );

      final seenAuth = <String?>[];
      final seenCustom = <String?>[];
      var finishedSendingBody = false;
      final gateAfterFirstChunk = Completer<void>();

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      unawaited(() async {
        await for (final req in server) {
          seenAuth.add(req.headers.value(HttpHeaders.authorizationHeader));
          seenCustom.add(req.headers.value('x-distributor-test'));
          final name = req.uri.pathSegments.last;
          if (name == 'releases.$_osChannel.json') {
            final body = utf8.encode(
              jsonEncode({
                'Assets': [pkg.assetJson],
              }),
            );
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..contentLength = body.length
              ..add(body);
            await req.response.close();
          } else if (name == pkg.fileName) {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.binary
              ..contentLength = pkg.bytes.length;
            // Send ~40% of the archive, flush, then wait until the client
            // observes an intermediate progress event before sending the rest.
            final split = (pkg.bytes.length * 2) ~/ 5;
            req.response.add(pkg.bytes.sublist(0, split));
            await req.response.flush();
            await gateAfterFirstChunk.future.timeout(
              const Duration(seconds: 10),
              onTimeout: () {},
            );
            req.response.add(pkg.bytes.sublist(split));
            await req.response.flush();
            finishedSendingBody = true;
            await req.response.close();
          } else {
            req.response.statusCode = HttpStatus.notFound;
            await req.response.close();
          }
        }
      }());

      final client = VelopackClient(
        source: VelopackHttpSource.bearer(
          url: 'http://127.0.0.1:${server.port}',
          token: 'top-secret',
          headers: const {'X-Distributor-Test': 'yes'},
          timeoutMilliseconds: 15000,
        ),
        locator: install.locator,
      );

      final check = await client.checkForUpdates();
      expect(check.hasUpdate, isTrue);

      final progressEvents = <int>[];
      var observedMidTransferProgress = false;

      await for (final p in client.downloadUpdatesStream(check.updateInfo!)) {
        progressEvents.add(p);
        if (p > 0 && p < 100 && !finishedSendingBody) {
          observedMidTransferProgress = true;
          if (!gateAfterFirstChunk.isCompleted) {
            gateAfterFirstChunk.complete();
          }
        }
      }

      expect(
        observedMidTransferProgress,
        isTrue,
        reason:
            'Expected intermediate progress event before HTTP transfer completed; saw $progressEvents',
      );
      expect(progressEvents.last, 100);
      for (var i = 1; i < progressEvents.length; i++) {
        expect(progressEvents[i], greaterThanOrEqualTo(progressEvents[i - 1]));
      }
      expect(seenAuth, everyElement('Bearer top-secret'));
      expect(seenCustom, everyElement('yes'));

      final afterStatus = await client.inspect();
      expect(afterStatus.pendingRestartAsset, isNotNull);
      expect(afterStatus.pendingRestartAsset!.version, '1.1.0');
    });

    test('handles early stream cancellation safely and rejects overlapping downloads', () async {
      final install = await _TestInstallation.create(version: '1.0.0');
      addTearDown(install.dispose);

      final pkg = _buildTestNupkg(
        version: '1.2.0',
        payloadBytes: 4 * 1024 * 1024,
      );
      final releaseGate = Completer<void>();

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      unawaited(() async {
        await for (final req in server) {
          final name = req.uri.pathSegments.last;
          if (name == 'releases.$_osChannel.json') {
            final body = utf8.encode(
              jsonEncode({
                'Assets': [pkg.assetJson],
              }),
            );
            req.response
              ..statusCode = HttpStatus.ok
              ..contentLength = body.length
              ..add(body);
            await req.response.close();
          } else if (name == pkg.fileName) {
            req.response
              ..statusCode = HttpStatus.ok
              ..contentLength = pkg.bytes.length;
            final mid = pkg.bytes.length ~/ 2;
            req.response.add(pkg.bytes.sublist(0, mid));
            await req.response.flush();
            await releaseGate.future.timeout(
              const Duration(seconds: 10),
              onTimeout: () {},
            );
            req.response.add(pkg.bytes.sublist(mid));
            await req.response.flush();
            await req.response.close();
          }
        }
      }());

      final client = VelopackClient(
        source: VelopackHttpSource(url: 'http://127.0.0.1:${server.port}'),
        locator: install.locator,
      );
      final check = await client.checkForUpdates();
      expect(check.hasUpdate, isTrue);

      final gotFirstProgress = Completer<void>();
      late StreamSubscription<int> sub;
      sub = client.downloadUpdatesStream(check.updateInfo!).listen((p) {
        if (p > 0 && !gotFirstProgress.isCompleted) {
          gotFirstProgress.complete();
        }
      });

      await gotFirstProgress.future.timeout(const Duration(seconds: 10));

      // Overlapping download while the first is in progress must fail cleanly.
      await expectLater(
        () => client.downloadUpdates(check.updateInfo!),
        throwsA(
          isA<VelopackException>().having(
            (e) => e.isOperationInProgress,
            'isOperationInProgress',
            isTrue,
          ),
        ),
      );

      // Cancel stream early; release server gate so background isolate exits
      // cleanly without crashing NativeCallable.listener.
      await sub.cancel();
      releaseGate.complete();

      // Wait briefly for the first background download to release its guard,
      // then confirm a fresh checkAndDownloadUpdates call succeeds cleanly.
      VelopackUpdateInfo? completed;
      for (var attempt = 0; attempt < 40; attempt++) {
        try {
          completed = await client.checkAndDownloadUpdates();
          break;
        } on VelopackException catch (e) {
          if (!e.isOperationInProgress) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      expect(completed, isNotNull);
      expect(completed!.targetFullRelease.version, '1.2.0');
    });

    test(
      'checkAndDownloadUpdates returns downloaded info or null when up to date',
      () async {
        final install = await _TestInstallation.create(version: '1.0.0');
        addTearDown(install.dispose);

        final pkg = _buildTestNupkg(version: '1.3.0');
        File('${install.feedDir.path}/${pkg.fileName}')
            .writeAsBytesSync(pkg.bytes);
        final feedFile =
            File('${install.feedDir.path}/releases.$_osChannel.json')
              ..writeAsStringSync(
                jsonEncode({
                  'Assets': [pkg.assetJson],
                }),
              );

        final client = VelopackClient(
          source: VelopackFileSource(path: install.feedDir.path),
          locator: install.locator,
        );

        final progress = <int>[];
        final downloaded = await client.checkAndDownloadUpdates(
          onProgress: progress.add,
        );
        expect(downloaded, isNotNull);
        expect(downloaded!.targetFullRelease.version, '1.3.0');
        expect(progress, isNotEmpty);
        expect(progress.last, 100);

        // Now point feed to current version -> null.
        final samePkg = _buildTestNupkg(version: '1.0.0');
        feedFile.writeAsStringSync(
          jsonEncode({
            'Assets': [samePkg.assetJson],
          }),
        );
        final none = await client.checkAndDownloadUpdates();
        expect(none, isNull);
      },
    );

    test(
      'VelopackGitLabSource checks and downloads via GitLab API v4',
      () async {
        final install = await _TestInstallation.create(version: '1.0.0');
        addTearDown(install.dispose);

        final pkg = _buildTestNupkg(version: '1.4.0');
        final feedJson = jsonEncode({
          'Assets': [pkg.assetJson],
        });
        final receivedTokens = <String?>[];

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        unawaited(() async {
          await for (final req in server) {
            receivedTokens.add(req.headers.value('private-token'));
            final path = req.uri.path;
            if (path == '/api/v4/projects/42/releases') {
              final base = 'http://127.0.0.1:${server.port}/files';
              final body = utf8.encode(
                jsonEncode([
                  {
                    'name': 'v2.0.0-upcoming',
                    'upcoming_release': true,
                    'released_at': '2026-12-10T00:00:00Z',
                    'assets': {'count': 0, 'links': <Object>[]},
                  },
                  {
                    'name': 'v1.4.0',
                    'upcoming_release': false,
                    'released_at': '2026-12-09T00:00:00Z',
                    'assets': {
                      'count': 2,
                      'links': [
                        {
                          'name': 'releases.$_osChannel.json',
                          'url': '$base/releases.$_osChannel.json',
                        },
                        {'name': pkg.fileName, 'url': '$base/${pkg.fileName}'},
                      ],
                    },
                  },
                ]),
              );
              req.response
                ..statusCode = HttpStatus.ok
                ..headers.contentType = ContentType.json
                ..contentLength = body.length
                ..add(body);
              await req.response.close();
            } else if (path == '/files/releases.$_osChannel.json') {
              final body = utf8.encode(feedJson);
              req.response
                ..statusCode = HttpStatus.ok
                ..contentLength = body.length
                ..add(body);
              await req.response.close();
            } else if (path == '/files/${pkg.fileName}') {
              req.response
                ..statusCode = HttpStatus.ok
                ..contentLength = pkg.bytes.length
                ..add(pkg.bytes);
              await req.response.close();
            } else {
              req.response.statusCode = HttpStatus.notFound;
              await req.response.close();
            }
          }
        }());

        final client = VelopackClient(
          source: VelopackGitLabSource.project(
            projectPathOrId: '42',
            baseUrl: 'http://127.0.0.1:${server.port}',
            accessToken: 'gl-secret',
          ),
          locator: install.locator,
        );

        final downloaded = await client.checkAndDownloadUpdates();
        expect(downloaded, isNotNull);
        expect(downloaded!.targetFullRelease.version, '1.4.0');
        expect(receivedTokens, isNotEmpty);
        expect(receivedTokens, everyElement('gl-secret'));
      },
    );

    test('VelopackGiteaSource checks and downloads via Gitea API v1', () async {
      final install = await _TestInstallation.create(version: '1.0.0');
      addTearDown(install.dispose);

      final pkg = _buildTestNupkg(version: '1.5.0');
      final feedJson = jsonEncode({
        'Assets': [pkg.assetJson],
      });
      final receivedAuth = <String?>[];

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      unawaited(() async {
        await for (final req in server) {
          receivedAuth.add(req.headers.value(HttpHeaders.authorizationHeader));
          final path = req.uri.path;
          if (path == '/api/v1/repos/acme/app/releases') {
            final base = 'http://127.0.0.1:${server.port}/dl';
            final body = utf8.encode(
              jsonEncode([
                {
                  'name': 'v1.5.0',
                  'prerelease': false,
                  'published_at': '2026-12-09T00:00:00Z',
                  'assets': [
                    {
                      'name': 'releases.$_osChannel.json',
                      'browser_download_url': '$base/releases.$_osChannel.json',
                    },
                    {
                      'name': pkg.fileName,
                      'browser_download_url': '$base/${pkg.fileName}',
                    },
                  ],
                },
              ]),
            );
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..contentLength = body.length
              ..add(body);
            await req.response.close();
          } else if (path == '/dl/releases.$_osChannel.json') {
            final body = utf8.encode(feedJson);
            req.response
              ..statusCode = HttpStatus.ok
              ..contentLength = body.length
              ..add(body);
            await req.response.close();
          } else if (path == '/dl/${pkg.fileName}') {
            req.response
              ..statusCode = HttpStatus.ok
              ..contentLength = pkg.bytes.length
              ..add(pkg.bytes);
            await req.response.close();
          } else {
            req.response.statusCode = HttpStatus.notFound;
            await req.response.close();
          }
        }
      }());

      final client = VelopackClient(
        source: VelopackGiteaSource(
          repoUrl: 'http://127.0.0.1:${server.port}/acme/app',
          accessToken: 'gt-secret',
        ),
        locator: install.locator,
      );

      final downloaded = await client.checkAndDownloadUpdates();
      expect(downloaded, isNotNull);
      expect(downloaded!.targetFullRelease.version, '1.5.0');
      expect(receivedAuth, isNotEmpty);
      expect(receivedAuth, everyElement('token gt-secret'));
    });

    test(
      'VelopackGitHubSource works against custom GitHub Enterprise host',
      () async {
        final install = await _TestInstallation.create(version: '1.0.0');
        addTearDown(install.dispose);

        final pkg = _buildTestNupkg(version: '1.6.0');
        final feedJson = jsonEncode({
          'Assets': [pkg.assetJson],
        });
        final receivedAuth = <String?>[];

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        unawaited(() async {
          await for (final req in server) {
            receivedAuth.add(
              req.headers.value(HttpHeaders.authorizationHeader),
            );
            final path = req.uri.path;
            if (path == '/api/v3/repos/acme/app/releases') {
              final base = 'http://127.0.0.1:${server.port}/assets';
              final body = utf8.encode(
                jsonEncode([
                  {
                    'name': 'v1.6.0',
                    'prerelease': false,
                    'published_at': '2026-12-09T00:00:00Z',
                    'assets': [
                      {
                        'name': 'releases.$_osChannel.json',
                        'url': '$base/releases.$_osChannel.json',
                      },
                      {'name': pkg.fileName, 'url': '$base/${pkg.fileName}'},
                    ],
                  },
                ]),
              );
              req.response
                ..statusCode = HttpStatus.ok
                ..headers.contentType = ContentType.json
                ..contentLength = body.length
                ..add(body);
              await req.response.close();
            } else if (path == '/assets/releases.$_osChannel.json') {
              final body = utf8.encode(feedJson);
              req.response
                ..statusCode = HttpStatus.ok
                ..contentLength = body.length
                ..add(body);
              await req.response.close();
            } else if (path == '/assets/${pkg.fileName}') {
              req.response
                ..statusCode = HttpStatus.ok
                ..contentLength = pkg.bytes.length
                ..add(pkg.bytes);
              await req.response.close();
            } else {
              req.response.statusCode = HttpStatus.notFound;
              await req.response.close();
            }
          }
        }());

        final client = VelopackClient(
          source: VelopackGitHubSource(
            repoUrl: 'http://127.0.0.1:${server.port}/acme/app',
            accessToken: 'ghe-token',
          ),
          locator: install.locator,
        );

        final downloaded = await client.checkAndDownloadUpdates();
        expect(downloaded, isNotNull);
        expect(downloaded!.targetFullRelease.version, '1.6.0');
        expect(receivedAuth, isNotEmpty);
        expect(receivedAuth, everyElement('Bearer ghe-token'));
      },
    );

    test('VelopackFlowSource supports both check+download separately and checkAndDownloadUpdates', () async {
      final install = await _TestInstallation.create(version: '1.0.0');
      addTearDown(install.dispose);

      final pkg = _buildTestNupkg(version: '1.7.0');
      var manifestRequests = 0;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      unawaited(() async {
        await for (final req in server) {
          final path = req.uri.path;
          if (path == '/v1.0/manifest/SampleApp/$_osChannel') {
            manifestRequests++;
            final body = utf8.encode(
              jsonEncode([
                {'Id': 'rel_170', ...pkg.assetJson},
              ]),
            );
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..contentLength = body.length
              ..add(body);
            await req.response.close();
          } else if (path == '/v1.0/download/rel_170') {
            req.response
              ..statusCode = HttpStatus.ok
              ..contentLength = pkg.bytes.length
              ..add(pkg.bytes);
            await req.response.close();
          } else {
            req.response.statusCode = HttpStatus.notFound;
            await req.response.close();
          }
        }
      }());

      final client = VelopackClient(
        source: VelopackFlowSource(baseUri: 'http://127.0.0.1:${server.port}/'),
        locator: install.locator,
      );

      // 1) Separate checkForUpdates -> downloadUpdates (verifies priming of
      //    VelopackFlowSource's internal asset_ids map).
      final check = await client.checkForUpdates();
      expect(check.hasUpdate, isTrue);
      await client.downloadUpdates(check.updateInfo!);
      expect((await client.inspect()).pendingRestartAsset?.version, '1.7.0');

      // 2) Single-session checkAndDownloadUpdates hits manifest only once.
      final beforeSingleSession = manifestRequests;
      final combined = await client.checkAndDownloadUpdates();
      expect(combined?.targetFullRelease.version, '1.7.0');
      expect(manifestRequests - beforeSingleSession, 1);
    });

    test('VelopackCustomSource runs async Dart callbacks safely with real-time progress and error propagation', () async {
      final install = await _TestInstallation.create(version: '1.0.0');
      addTearDown(install.dispose);

      final pkg = _buildTestNupkg(version: '1.8.0', payloadBytes: 256 * 1024);
      // Capture a non-sendable object to prove callbacks execute on the
      // caller's isolate without crossing an Isolate boundary.
      final unsendable = ReceivePort();
      addTearDown(unsendable.close);

      final requestedFeeds = <String>[];
      final downloadedAssets = <String>[];

      final customSource = VelopackCustomSource(
        description: 'in-memory-test',
        fetchReleaseFeed: (releasesFileName) async {
          unsendable.hashCode;
          requestedFeeds.add(releasesFileName);
          return jsonEncode({
            'Assets': [pkg.assetJson],
          });
        },
        downloadAsset: (asset) async {
          unsendable.hashCode;
          downloadedAssets.add(asset.fileName);
          return VelopackAssetDownload(
            contentLength: pkg.bytes.length,
            stream: Stream<List<int>>.fromIterable([
              pkg.bytes.sublist(0, pkg.bytes.length ~/ 2),
              pkg.bytes.sublist(pkg.bytes.length ~/ 2),
            ]),
          );
        },
      );

      final client = VelopackClient(
        source: customSource,
        locator: install.locator,
      );

      // inspect() works without invoking network callbacks.
      final status = await client.inspect();
      expect(status.isInstalled, isTrue);
      expect(requestedFeeds, isEmpty);

      final check = await client.checkForUpdates();
      expect(check.hasUpdate, isTrue);
      expect(requestedFeeds, ['releases.$_osChannel.json']);

      final progress = await client
          .downloadUpdatesStream(check.updateInfo!)
          .toList();
      expect(progress, isNotEmpty);
      expect(progress.last, 100);
      expect(downloadedAssets, [pkg.fileName]);

      // Callback failures propagate cleanly as VelopackException.
      final failingClient = VelopackClient(
        source: VelopackCustomSource(
          fetchReleaseFeed: (_) async => throw StateError('boom-feed'),
          downloadAsset: (_) async => throw StateError('boom-download'),
        ),
        locator: install.locator,
      );
      await expectLater(
        failingClient.checkForUpdates,
        throwsA(
          isA<VelopackException>().having(
            (e) => e.message,
            'message',
            contains('boom-feed'),
          ),
        ),
      );
    });

    test('applyUpdatesAndRestart and applyUpdatesAndExit honor onBeforeExit and onExit', () async {
      final install = await _TestInstallation.create(version: '1.0.0');
      addTearDown(install.dispose);

      final pkg = _buildTestNupkg(version: '1.9.0');
      File('${install.feedDir.path}/${pkg.fileName}')
          .writeAsBytesSync(pkg.bytes);
      File('${install.feedDir.path}/releases.$_osChannel.json')
          .writeAsStringSync(
            jsonEncode({
              'Assets': [pkg.assetJson],
            }),
          );

      final client = VelopackClient(
        source: VelopackFileSource(path: install.feedDir.path),
        locator: install.locator,
      );
      final downloaded = await client.checkAndDownloadUpdates();
      expect(downloaded, isNotNull);
      final asset = downloaded!.targetFullRelease;

      // 1) Returning false from onBeforeExit cancels cleanly without running
      //    the updater or exiting.
      var exitCalled = false;
      final cancelled = await client.applyUpdatesAndRestart(
        asset,
        onBeforeExit: () async => false,
        onExit: () {
          exitCalled = true;
        },
      );
      expect(cancelled, isFalse);
      expect(exitCalled, isFalse);
      expect(install.argsLogFile.existsSync(), isFalse);

      // 2) Proceeding launches updater with restart args, then calls onExit.
      final callOrder = <String>[];
      final restarted = await client.applyUpdatesAndRestart(
        asset,
        restartArgs: const ['--reopen', 'demo.proj'],
        onBeforeExit: () async {
          callOrder.add('beforeExit');
          expect(install.argsLogFile.existsSync(), isFalse);
          return true;
        },
        onExit: () {
          callOrder.add('onExit');
        },
      );
      expect(restarted, isTrue);
      expect(callOrder, ['beforeExit', 'onExit']);

      // Wait briefly for the detached mock updater script to flush args.
      for (var i = 0; i < 40 && !install.argsLogFile.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(install.argsLogFile.existsSync(), isTrue);
      final restartArgsLog = install.argsLogFile.readAsStringSync();
      expect(restartArgsLog, contains('apply'));
      expect(restartArgsLog, contains('--waitPid'));
      expect(restartArgsLog, isNot(contains('--norestart')));
      expect(restartArgsLog, contains('--reopen'));
      expect(restartArgsLog, contains('demo.proj'));

      // 3) applyUpdatesAndExit passes --norestart and --silent.
      install.argsLogFile.deleteSync();
      var exitOnlyCalled = false;
      final appliedExit = await client.applyUpdatesAndExit(
        asset,
        silent: true,
        onBeforeExit: () => true,
        onExit: () {
          exitOnlyCalled = true;
        },
      );
      expect(appliedExit, isTrue);
      expect(exitOnlyCalled, isTrue);
      for (var i = 0; i < 40 && !install.argsLogFile.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      final exitArgsLog = install.argsLogFile.readAsStringSync();
      expect(exitArgsLog, contains('--silent'));
      expect(exitArgsLog, contains('--norestart'));

      // 4) If the package is missing on disk, throws and does NOT call onExit.
      var exitOnErrorCalled = false;
      final missingAsset = VelopackAsset(
        packageId: asset.packageId,
        version: '9.9.9',
        type: 'Full',
        fileName: 'does-not-exist.nupkg',
        sha1: '',
        sha256: '',
        size: 0,
        notesMarkdown: '',
        notesHtml: '',
      );
      await expectLater(
        () => client.applyUpdatesAndExit(
          missingAsset,
          onExit: () {
            exitOnErrorCalled = true;
          },
        ),
        throwsA(isA<VelopackException>()),
      );
      expect(exitOnErrorCalled, isFalse);
    });

    test('VelopackApp.run and VelopackLogger work cleanly in VM mode', () async {
      final install = await _TestInstallation.create(version: '1.0.0');
      addTearDown(install.dispose);

      VelopackLogger.clear();
      final streamed = <VelopackLogEntry>[];
      final direct = <VelopackLogEntry>[];
      final sub = VelopackLogger.stream.listen(streamed.add);
      addTearDown(() async {
        await sub.cancel();
        VelopackLogger.setListener(null);
      });
      VelopackLogger.setListener(direct.add, replayRecent: false);

      final events = VelopackApp.run(
        VelopackAppOptions(
          autoApplyOnStartup: false,
          args: const [],
          locator: install.locator,
        ),
      );
      expect(events.didAutoHookRun, isFalse);
      expect(events.wasAutoApplyDisabled, isTrue);
      expect(VelopackApp.startupEvents, equals(events));

      // Trigger a client log entry and verify both stream and direct listener.
      final client = VelopackClient(
        source: VelopackFileSource(path: install.feedDir.path),
        locator: install.locator,
      );
      File('${install.feedDir.path}/releases.$_osChannel.json')
          .writeAsStringSync(jsonEncode({'Assets': <Object>[]}));
      await client.checkForUpdates();
      await Future<void>.delayed(Duration.zero);

      expect(VelopackLogger.recentEntries, isNotEmpty);
      expect(direct, isNotEmpty);
      expect(streamed, isNotEmpty);
      expect(
        streamed.any((e) => e.message.contains('Remote release feed is empty')),
        isTrue,
      );

      // Replaying buffered entries into a newly attached listener delivers
      // recent entries immediately.
      final replayed = <VelopackLogEntry>[];
      VelopackLogger.setListener(replayed.add, replayRecent: true);
      expect(replayed.length, VelopackLogger.recentEntries.length);

      VelopackLogger.clear();
      expect(VelopackLogger.recentEntries, isEmpty);
      VelopackLogger.dispose();
    });

    test(
      'VelopackApp.run captures onFirstRun and onRestarted hooks and cleans up native pointers',
      () async {
        final install = await _TestInstallation.create(version: '2.3.4');
        addTearDown(install.dispose);

        final setenv = ffi.DynamicLibrary.process()
            .lookupFunction<
              ffi.Int32 Function(
                ffi.Pointer<Utf8>,
                ffi.Pointer<Utf8>,
                ffi.Int32,
              ),
              int Function(ffi.Pointer<Utf8>, ffi.Pointer<Utf8>, int)
            >('setenv');

        using((arena) {
          setenv(
            'VELOPACK_FIRSTRUN'.toNativeUtf8(allocator: arena),
            '1'.toNativeUtf8(allocator: arena),
            1,
          );
          setenv(
            'VELOPACK_RESTART'.toNativeUtf8(allocator: arena),
            '1'.toNativeUtf8(allocator: arena),
            1,
          );
        });

        String? firstRunVer;
        String? restartedVer;
        final events = VelopackApp.run(
          VelopackAppOptions(
            autoApplyOnStartup: false,
            args: const [],
            locator: install.locator,
            onFirstRun: (v) => firstRunVer = v,
            onRestarted: (v) => restartedVer = v,
          ),
        );

        expect(firstRunVer, '2.3.4');
        expect(restartedVer, '2.3.4');
        expect(events.isFirstRun, isTrue);
        expect(events.firstRunVersion, '2.3.4');
        expect(events.isRestartedAfterUpdate, isTrue);
        expect(events.restartedVersion, '2.3.4');
        expect(VelopackApp.startupEvents, equals(events));

        // Second run after Velopack removed the env vars must NOT invoke
        // dangling hooks from the first run.
        final second = VelopackApp.run(
          VelopackAppOptions(
            autoApplyOnStartup: false,
            args: const [],
            locator: install.locator,
          ),
        );
        expect(second.isFirstRun, isFalse);
        expect(second.isRestartedAfterUpdate, isFalse);
      },
      skip: Platform.isWindows
          ? 'Uses POSIX setenv for env simulation.'
          : false,
    );
  });
}
