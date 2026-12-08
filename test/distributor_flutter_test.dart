@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:distributor_flutter/distributor_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VelopackUpdateSource.parse', () {
    test('parses GitHub repository URLs into VelopackGitHubSource', () {
      final source = VelopackUpdateSource.parse(
        'https://github.com/vantu03/minicut/',
      );
      expect(source, isA<VelopackGitHubSource>());
      expect(source.location, 'https://github.com/vantu03/minicut');
      expect((source as VelopackGitHubSource).prerelease, isFalse);

      final beta = VelopackUpdateSource.parse(
        'https://github.com/vantu03/minicut.git',
        prerelease: true,
      );
      expect(beta, isA<VelopackGitHubSource>());
      expect(beta.location, 'https://github.com/vantu03/minicut');
      expect((beta as VelopackGitHubSource).prerelease, isTrue);
    });

    test('parses HTTP feed URLs into VelopackHttpSource', () {
      final source = VelopackUpdateSource.parse('http://127.0.0.1:8080/feed');
      expect(source, isA<VelopackHttpSource>());
      expect(source.location, 'http://127.0.0.1:8080/feed');
    });

    test('parses filesystem paths into VelopackFileSource', () {
      final source = VelopackUpdateSource.parse('/tmp/velopack-releases');
      expect(source, isA<VelopackFileSource>());
      expect(source.location, '/tmp/velopack-releases');
    });
  });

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

    test(
      'inspects manifest and checks local FileSource feed through real velopack_libc',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'distributor_flutter_test_',
        );
        addTearDown(() => tempDir.delete(recursive: true));

        final appDir = Directory('${tempDir.path}/app')..createSync();
        final packagesDir = Directory('${tempDir.path}/packages')..createSync();
        final feedDir = Directory('${tempDir.path}/feed')..createSync();
        final updateBin = File('${tempDir.path}/UpdateNix')..createSync();
        final osName = Platform.isWindows
            ? 'win'
            : (Platform.isMacOS ? 'osx' : 'linux');
        final manifest = File('${appDir.path}/sq.version')
          ..writeAsStringSync('''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://schemas.microsoft.com/packaging/2010/07/nuspec.xsd">
  <metadata>
    <id>SampleApp</id>
    <version>1.0.0</version>
    <title>SampleApp</title>
    <authors>SampleApp</authors>
    <channel>$osName</channel>
    <os>$osName</os>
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

        final feedFile = File('${feedDir.path}/releases.$osName.json');
        feedFile.writeAsStringSync(jsonEncode({'Assets': <Object>[]}));

        final client = VelopackClient(
          source: VelopackFileSource(path: feedDir.path),
          locator: locator,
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
        expect(emptyCheck.updateInfo, isNull);

        feedFile.writeAsStringSync(
          jsonEncode({
            'Assets': [
              {
                'PackageId': 'SampleApp',
                'Version': '1.0.1',
                'Type': 'Full',
                'FileName': 'SampleApp-1.0.1-$osName-full.nupkg',
                'SHA1': '0000000000000000000000000000000000000000',
                'SHA256':
                    '0000000000000000000000000000000000000000000000000000000000000000',
                'Size': 4096,
                'NotesMarkdown': 'Bug fixes',
                'NotesHTML': '<p>Bug fixes</p>',
              },
            ],
          }),
        );

        final availableCheck = await client.checkForUpdates();
        expect(
          availableCheck.status,
          VelopackUpdateCheckStatus.updateAvailable,
        );
        expect(availableCheck.updateInfo, isNotNull);
        expect(
          availableCheck.updateInfo!.targetFullRelease.packageId,
          'SampleApp',
        );
        expect(availableCheck.updateInfo!.targetFullRelease.version, '1.0.1');
        expect(availableCheck.updateInfo!.targetFullRelease.size, 4096);
        expect(
          availableCheck.updateInfo!.targetFullRelease.notesMarkdown,
          'Bug fixes',
        );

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
      },
    );
  });
}
