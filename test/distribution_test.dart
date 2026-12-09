// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:distributor_flutter/distributor_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppVersion SemVer parsing and precedence', () {
    test(
      'parses standard, prefixed, two-part, pre-release, and build metadata',
      () {
        expect(AppVersion.parse('v1.2.3'), AppVersion.parse('1.2.3'));
        expect(AppVersion.parse('1.2'), AppVersion.parse('1.2.0'));
        expect(AppVersion.parse('1.2.3+10'), AppVersion.parse('1.2.3+99'));
        expect(AppVersion.parse('1.2.3-beta.1+5').isPreRelease, isTrue);
        expect(AppVersion.parse('1.2.3-beta.1+5').toString(), '1.2.3-beta.1+5');
        expect(AppVersion.tryParse(''), isNull);
        expect(AppVersion.tryParse('not-a-version'), isNull);
        expect(AppVersion.tryParse('1.2.3-'), isNull);
        expect(AppVersion.tryParse('1.2.3+'), isNull);
        expect(() => AppVersion.parse('abc'), throwsFormatException);
      },
    );

    test('orders versions according to SemVer 2.0.0 rules', () {
      expect(
        AppVersion.parse('1.0.0-alpha') < AppVersion.parse('1.0.0-alpha.1'),
        isTrue,
      );
      expect(
        AppVersion.parse('1.0.0-beta.2') < AppVersion.parse('1.0.0-beta.10'),
        isTrue,
      );
      expect(
        AppVersion.parse('1.0.0-1') < AppVersion.parse('1.0.0-alpha'),
        isTrue,
      );
      expect(
        AppVersion.parse('1.0.0-rc.1') < AppVersion.parse('1.0.0'),
        isTrue,
      );
      expect(AppVersion.parse('1.0.0') < AppVersion.parse('1.0.1'), isTrue);
      expect(AppVersion.parse('1.9.9') < AppVersion.parse('2.0.0'), isTrue);
      expect(AppVersion.parse('2.0.0') >= AppVersion.parse('2.0.0'), isTrue);
    });
  });

  group('AppStoreSource (iOS)', () {
    test('builds canonical iTunes lookup and store URIs', () {
      const byBundle = AppStoreSource(
        bundleId: 'com.example.app',
        countryCode: 'VN',
      );
      expect(
        byBundle.buildLookupUri().toString(),
        'https://itunes.apple.com/lookup?bundleId=com.example.app&country=vn',
      );
      expect(byBundle.storeUri, isNull);

      const byId = AppStoreSource(appId: 'id123456789', countryCode: 'us');
      expect(
        byId.buildLookupUri().toString(),
        'https://itunes.apple.com/lookup?id=123456789&country=us',
      );
      expect(
        byId.storeUri.toString(),
        'https://apps.apple.com/us/app/id123456789',
      );
    });

    test('checks iTunes Lookup API over HTTP and compares versions', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var responsePayload = <String, Object?>{
        'resultCount': 1,
        'results': [
          {
            'version': '2.1.0',
            'releaseNotes': 'Faster exports and bug fixes.',
            'trackViewUrl': 'https://apps.apple.com/us/app/demo/id999888',
          },
        ],
      };

      unawaited(() async {
        await for (final req in server) {
          final body = utf8.encode(jsonEncode(responsePayload));
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..contentLength = body.length
            ..add(body);
          await req.response.close();
        }
      }());

      final source = AppStoreSource(
        bundleId: 'com.example.demo',
        countryCode: 'us',
        lookupBaseUri: 'http://127.0.0.1:${server.port}/lookup',
      );

      final newer = AppDistributor(
        currentVersion: '2.0.0',
        ios: source,
        platformOverride: AppDistributionPlatform.ios,
      );
      final res = await newer.checkForUpdates();
      expect(res.hasUpdate, isTrue);
      expect(res.channelType, AppDistributionChannelType.appStore);
      expect(res.deliveryMode, AppUpdateDeliveryMode.storeRedirect);
      expect(res.latestVersion, '2.1.0');
      expect(res.releaseNotes, 'Faster exports and bug fixes.');
      expect(
        res.actionUrl.toString(),
        'https://apps.apple.com/us/app/demo/id999888',
      );

      final upToDate = AppDistributor(
        currentVersion: '2.1.0',
        ios: source,
        platformOverride: AppDistributionPlatform.ios,
      );
      expect(
        (await upToDate.checkForUpdates()).status,
        AppUpdateCheckStatus.noUpdateAvailable,
      );

      responsePayload = {'resultCount': 0, 'results': <Object>[]};
      expect(
        (await newer.checkForUpdates()).status,
        AppUpdateCheckStatus.remoteIsEmpty,
      );
    });
  });

  group('GooglePlaySource (Android)', () {
    test(
      'builds storeUri and marketUri and falls back from market:// to https://',
      () async {
        const source = GooglePlaySource(
          packageName: 'com.example.demo',
          countryCode: 'vn',
          languageCode: 'vi',
        );
        expect(
          source.storeUri.toString(),
          'https://play.google.com/store/apps/details?id=com.example.demo&gl=VN&hl=vi',
        );
        expect(
          source.marketUri.toString(),
          'market://details?id=com.example.demo',
        );

        final openedUris = <Uri>[];
        final distributor = AppDistributor(
          currentVersion: '1.0.0',
          android: source,
          platformOverride: AppDistributionPlatform.android,
          urlOpener: (uri) {
            openedUris.add(uri);
            // Simulate market:// unavailable so distributor falls back to https://.
            return uri.scheme == 'https';
          },
        );

        final check = await distributor.checkForUpdates();
        expect(check.status, AppUpdateCheckStatus.unavailable);
        expect(check.actionUrl, source.storeUri);
        expect(check.marketUrl, source.marketUri);

        final opened = await distributor.openUpdateAction(check);
        expect(opened, isTrue);
        expect(openedUris, [source.marketUri, source.storeUri]);
      },
    );

    test('resolves Android release from platform-keyed JSON manifest with custom headers', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? receivedKey;
      unawaited(() async {
        await for (final req in server) {
          receivedKey = req.headers.value('x-release-key');
          final body = utf8.encode(
            jsonEncode({
              'platforms': {
                'android': {
                  'version': '1.4.0',
                  'releaseNotes': 'Android performance improvements',
                  'mandatory': true,
                },
              },
            }),
          );
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..contentLength = body.length
            ..add(body);
          await req.response.close();
        }
      }());

      final distributor = AppDistributor(
        currentVersion: '1.3.0',
        android: GooglePlaySource(
          packageName: 'com.example.demo',
          manifestUrl: 'http://127.0.0.1:${server.port}/releases.json',
          headers: const {'X-Release-Key': 'secret'},
        ),
        platformOverride: AppDistributionPlatform.android,
      );

      final res = await distributor.checkForUpdates();
      expect(receivedKey, 'secret');
      expect(res.hasUpdate, isTrue);
      expect(res.channelType, AppDistributionChannelType.googlePlay);
      expect(res.deliveryMode, AppUpdateDeliveryMode.storeRedirect);
      expect(res.latestVersion, '1.4.0');
      expect(res.isMandatory, isTrue);
      expect(res.releaseNotes, 'Android performance improvements');
      expect(res.marketUrl.toString(), 'market://details?id=com.example.demo');
    });
  });

  group('ExternalUrlSource and AppDistributor routing', () {
    test('works on Web with injected httpGet and urlOpener', () async {
      Uri? opened;
      final distributor = AppDistributor(
        currentVersion: '1.0.0',
        web: const ExternalUrlSource(
          downloadUrl: 'https://example.com/downloads',
          manifestUrl: 'https://example.com/latest.json',
        ),
        platformOverride: AppDistributionPlatform.web,
        httpGet: (uri, headers, timeout) async => AppHttpResponse(
          statusCode: 200,
          body: jsonEncode({
            'version': '1.2.0',
            'downloadUrl': 'https://example.com/downloads/v1.2.0',
            'releaseNotes': 'New timeline controls',
          }),
        ),
        urlOpener: (uri) {
          opened = uri;
          return true;
        },
      );

      final res = await distributor.checkForUpdates();
      expect(res.hasUpdate, isTrue);
      expect(res.channelType, AppDistributionChannelType.externalUrl);
      expect(res.deliveryMode, AppUpdateDeliveryMode.externalDownload);
      expect(res.latestVersion, '1.2.0');
      expect(res.actionUrl.toString(), 'https://example.com/downloads/v1.2.0');

      expect(await distributor.openUpdateAction(res), isTrue);
      expect(opened, res.actionUrl);
    });

    test(
      'desktop falls back to ExternalUrlSource when outside a Velopack bundle',
      () async {
        final distributor = AppDistributor(
          currentVersion: '1.0.0',
          desktop: const VelopackClient(
            source: VelopackFileSource(path: '/nonexistent-dev-feed'),
          ),
          fallback: ExternalUrlSource(
            downloadUrl: 'https://example.com/download',
            releaseResolver: () async => AppReleaseMetadata(
              version: '1.5.0',
              downloadUrl: Uri.parse('https://example.com/download/1.5.0'),
              releaseNotes: 'Fallback desktop release',
            ),
          ),
          platformOverride: AppDistributionPlatform.linux,
        );

        final res = await distributor.checkForUpdates();
        expect(res.hasUpdate, isTrue);
        expect(res.channelType, AppDistributionChannelType.externalUrl);
        expect(res.deliveryMode, AppUpdateDeliveryMode.externalDownload);
        expect(res.latestVersion, '1.5.0');

        final noFallback = AppDistributor(
          currentVersion: '1.0.0',
          desktop: const VelopackClient(
            source: VelopackFileSource(path: '/nonexistent-dev-feed'),
          ),
          fallback: const ExternalUrlSource(
            downloadUrl: 'https://example.com/download',
          ),
          allowDesktopFallback: false,
          platformOverride: AppDistributionPlatform.linux,
        );
        final devRes = await noFallback.checkForUpdates();
        expect(devRes.status, AppUpdateCheckStatus.unavailable);
        expect(devRes.channelType, AppDistributionChannelType.velopack);
      },
    );

    test('rejects unsafe URL schemes in openUrl', () async {
      const distributor = AppDistributor();
      await expectLater(
        () => distributor.openUrl(Uri.parse('file:///etc/passwd')),
        throwsA(isA<VelopackException>()),
      );
      await expectLater(
        () => distributor.openUrl(Uri.parse('javascript:alert(1)')),
        throwsA(isA<VelopackException>()),
      );
    });

    test(
      'desktop Velopack path returns inAppVelopack when installed',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'distributor_facade_test_',
        );
        addTearDown(() => tempDir.delete(recursive: true));

        final appDir = Directory('${tempDir.path}/app')..createSync();
        final packagesDir = Directory('${tempDir.path}/packages')..createSync();
        final feedDir = Directory('${tempDir.path}/feed')..createSync();
        final updateBin = File('${tempDir.path}/UpdateNix')..createSync();
        final osChannel = Platform.isWindows
            ? 'win'
            : (Platform.isMacOS ? 'osx' : 'linux');
        final manifest = File('${appDir.path}/sq.version')
          ..writeAsStringSync('''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://schemas.microsoft.com/packaging/2010/07/nuspec.xsd">
  <metadata>
    <id>FacadeApp</id>
    <version>1.0.0</version>
    <title>FacadeApp</title>
    <authors>Test</authors>
    <channel>$osChannel</channel>
    <os>$osChannel</os>
    <machine>x64</machine>
  </metadata>
</package>''');

        File('${feedDir.path}/releases.$osChannel.json').writeAsStringSync(
          jsonEncode({
            'Assets': [
              {
                'PackageId': 'FacadeApp',
                'Version': '2.0.0',
                'Type': 'Full',
                'FileName': 'FacadeApp-2.0.0-$osChannel-full.nupkg',
                'SHA1': '0000000000000000000000000000000000000000',
                'SHA256': '0000000000000000000000000000000000000000000000000000000000000000',
                'Size': 2048,
                'NotesMarkdown': 'Major update',
                'NotesHTML': '<p>Major update</p>',
              },
            ],
          }),
        );

        final distributor = AppDistributor(
          desktop: VelopackClient(
            source: VelopackFileSource(path: feedDir.path),
            locator: VelopackLocatorConfig(
              rootAppDir: appDir.path,
              updateExePath: updateBin.path,
              packagesDir: packagesDir.path,
              manifestPath: manifest.path,
              currentBinaryDir: appDir.path,
              isPortable: true,
            ),
          ),
        );

        final res = await distributor.checkForUpdates();
        expect(res.hasUpdate, isTrue);
        expect(res.channelType, AppDistributionChannelType.velopack);
        expect(res.deliveryMode, AppUpdateDeliveryMode.inAppVelopack);
        expect(res.currentVersion, '1.0.0');
        expect(res.latestVersion, '2.0.0');
        expect(res.releaseNotes, 'Major update');
        expect(res.velopackUpdate, isNotNull);
      },
    );
  });
}
