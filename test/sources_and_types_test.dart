// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:distributor_flutter/distributor_flutter.dart';
import 'package:distributor_flutter/src/velopack_custom_source_server.dart';
import 'package:distributor_flutter/src/velopack_stub.dart' as stub;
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
        accessToken: 'ghp_secret',
        prerelease: true,
      );
      expect(beta, isA<VelopackGitHubSource>());
      final gh = beta as VelopackGitHubSource;
      expect(gh.location, 'https://github.com/vantu03/minicut');
      expect(gh.accessToken, 'ghp_secret');
      expect(gh.prerelease, isTrue);
    });

    test('parses GitLab repository and API URLs into VelopackGitLabSource', () {
      final repo = VelopackUpdateSource.parse(
        'https://gitlab.com/acme/desktop/editor.git',
        accessToken: 'glpat_123',
        prerelease: true,
      );
      expect(repo, isA<VelopackGitLabSource>());
      final gl = repo as VelopackGitLabSource;
      expect(
        gl.repoUrl,
        'https://gitlab.com/api/v4/projects/acme%2Fdesktop%2Feditor',
      );
      expect(gl.accessToken, 'glpat_123');
      expect(gl.prerelease, isTrue);

      final apiUrl = VelopackUpdateSource.parse(
        'https://gitlab.com/api/v4/projects/42/',
      );
      expect(apiUrl, isA<VelopackGitLabSource>());
      expect(apiUrl.location, 'https://gitlab.com/api/v4/projects/42');
    });

    test('constructs self-hosted GitLab project URL via factory', () {
      final source = VelopackGitLabSource.project(
        projectPathOrId: '/team/app.git',
        baseUrl: 'https://git.internal.example/',
        accessToken: 'tok',
      );
      expect(
        source.repoUrl,
        'https://git.internal.example/api/v4/projects/team%2Fapp',
      );
      expect(source.accessToken, 'tok');
    });

    test('parses Gitea repository URLs into VelopackGiteaSource', () {
      final source = VelopackUpdateSource.parse(
        'https://gitea.com/acme/app.git',
        accessToken: 'gt_tok',
        prerelease: true,
      );
      expect(source, isA<VelopackGiteaSource>());
      final gt = source as VelopackGiteaSource;
      expect(gt.repoUrl, 'https://gitea.com/acme/app');
      expect(gt.accessToken, 'gt_tok');
      expect(gt.prerelease, isTrue);
    });

    test('parses HTTP feed URLs with headers and timeout', () {
      final source = VelopackUpdateSource.parse(
        'http://127.0.0.1:8080/feed',
        headers: const {'X-API-Key': 'abc'},
        timeoutMilliseconds: 5000,
      );
      expect(source, isA<VelopackHttpSource>());
      final http = source as VelopackHttpSource;
      expect(http.location, 'http://127.0.0.1:8080/feed');
      expect(http.headers, const {'X-API-Key': 'abc'});
      expect(http.timeoutMilliseconds, 5000);
    });

    test('VelopackHttpSource.bearer sets Authorization header', () {
      final source = VelopackHttpSource.bearer(
        url: 'https://releases.example.com/app',
        token: 'secret-token',
        headers: const {'X-Tenant': 'pro'},
        timeoutMilliseconds: 15000,
      );
      expect(source.headers['Authorization'], 'Bearer secret-token');
      expect(source.headers['X-Tenant'], 'pro');
      expect(source.timeoutMilliseconds, 15000);
    });

    test('parses filesystem paths into VelopackFileSource', () {
      final source = VelopackUpdateSource.parse('/tmp/velopack-releases');
      expect(source, isA<VelopackFileSource>());
      expect(source.location, '/tmp/velopack-releases');
    });

    test('VelopackFlowSource exposes default and custom base URIs', () {
      const defaultFlow = VelopackFlowSource();
      expect(defaultFlow.location, 'https://api.velopack.io/');

      const customFlow = VelopackFlowSource(
        baseUri: 'https://flow.internal.example/',
      );
      expect(customFlow.location, 'https://flow.internal.example/');
    });
  });

  group('Data models and copyWith', () {
    test('VelopackUpdateOptions copyWith and equality', () {
      const base = VelopackUpdateOptions(
        allowVersionDowngrade: false,
        explicitChannel: 'beta',
        maximumDeltasBeforeFallback: 5,
      );
      final updated = base.copyWith(allowVersionDowngrade: true);
      expect(updated.allowVersionDowngrade, isTrue);
      expect(updated.explicitChannel, 'beta');
      expect(updated.maximumDeltasBeforeFallback, 5);

      final cleared = updated.copyWith(clearExplicitChannel: true);
      expect(cleared.explicitChannel, isNull);
      expect(cleared, isNot(equals(updated)));
      expect(
        base,
        equals(
          const VelopackUpdateOptions(
            allowVersionDowngrade: false,
            explicitChannel: 'beta',
            maximumDeltasBeforeFallback: 5,
          ),
        ),
      );
    });

    test('VelopackClient.copyWith replaces or clears optional fields', () {
      const sourceA = VelopackFileSource(path: '/tmp/a');
      const sourceB = VelopackFileSource(path: '/tmp/b');
      const opts = VelopackUpdateOptions(explicitChannel: 'beta');

      const client = VelopackClient(source: sourceA, options: opts);
      final switched = client.copyWith(source: sourceB, clearOptions: true);
      expect(switched.source, same(sourceB));
      expect(switched.options, isNull);
    });

    test('VelopackUpdateInfo.estimatedDownloadBytes prefers delta sum', () {
      const full = VelopackAsset(
        packageId: 'App',
        version: '2.0.0',
        type: 'Full',
        fileName: 'App-2.0.0-full.nupkg',
        sha1: '',
        sha256: '',
        size: 10000,
        notesMarkdown: '',
        notesHtml: '',
      );
      const delta1 = VelopackAsset(
        packageId: 'App',
        version: '1.1.0',
        type: 'Delta',
        fileName: 'App-1.1.0-delta.nupkg',
        sha1: '',
        sha256: '',
        size: 1200,
        notesMarkdown: '',
        notesHtml: '',
      );
      const delta2 = VelopackAsset(
        packageId: 'App',
        version: '2.0.0',
        type: 'Delta',
        fileName: 'App-2.0.0-delta.nupkg',
        sha1: '',
        sha256: '',
        size: 800,
        notesMarkdown: '',
        notesHtml: '',
      );

      const fullOnly = VelopackUpdateInfo(targetFullRelease: full);
      expect(fullOnly.estimatedDownloadBytes, 10000);

      const withDeltas = VelopackUpdateInfo(
        targetFullRelease: full,
        deltasToTarget: [delta1, delta2],
      );
      expect(withDeltas.estimatedDownloadBytes, 2000);
    });

    test('VelopackLogLevel.parse handles all levels and defaults to info', () {
      expect(VelopackLogLevel.parse('TRACE'), VelopackLogLevel.trace);
      expect(VelopackLogLevel.parse('debug'), VelopackLogLevel.debug);
      expect(VelopackLogLevel.parse('info'), VelopackLogLevel.info);
      expect(VelopackLogLevel.parse('warn'), VelopackLogLevel.warn);
      expect(VelopackLogLevel.parse('WARNING'), VelopackLogLevel.warn);
      expect(VelopackLogLevel.parse('error'), VelopackLogLevel.error);
      expect(VelopackLogLevel.parse('unknown'), VelopackLogLevel.info);
    });

    test('VelopackStartupEvents equality and string representation', () {
      const a = VelopackStartupEvents(
        didAutoHookRun: true,
        isFirstRun: true,
        firstRunVersion: '1.0.0',
      );
      const b = VelopackStartupEvents(
        didAutoHookRun: true,
        isFirstRun: true,
        firstRunVersion: '1.0.0',
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a.toString(), contains('1.0.0'));
    });
  });

  group('Pre-FFI source validation', () {
    test(
      'rejects invalid URLs before calling native source constructors',
      () async {
        final invalidSources = <VelopackUpdateSource>[
          const VelopackGitHubSource(repoUrl: 'not-a-url'),
          const VelopackGitLabSource(repoUrl: 'ftp://gitlab.com/a/b'),
          const VelopackGiteaSource(repoUrl: ''),
          const VelopackFlowSource(baseUri: 'invalid'),
          const VelopackHttpSource(url: 'not-http'),
          const VelopackHttpSource(
            url: 'https://example.com',
            timeoutMilliseconds: -1,
          ),
          const VelopackHttpSource(
            url: 'https://example.com',
            headers: {'': 'value'},
          ),
          const VelopackHttpSource(
            url: 'https://example.com',
            headers: {'X-Test': 'bad\r\nInjected: 1'},
          ),
          const VelopackFileSource(path: '   '),
        ];

        for (final source in invalidSources) {
          final client = VelopackClient(source: source);
          await expectLater(
            client.checkForUpdates,
            throwsA(isA<VelopackException>()),
            reason: 'Expected VelopackException for $source',
          );
        }
      },
    );
  });

  group('CustomSourceLoopbackServer security', () {
    test('rejects unauthenticated requests with HTTP 401', () async {
      final custom = VelopackCustomSource(
        fetchReleaseFeed: (_) async => '{"Assets":[]}',
        downloadAsset: (_) async =>
            const VelopackAssetDownload(stream: Stream.empty()),
      );
      final server = await CustomSourceLoopbackServer.start(custom);
      addTearDown(server.close);

      final httpClient = HttpClient();
      addTearDown(() => httpClient.close(force: true));

      final uri = Uri.parse('${server.toHttpSource().url}/releases.linux.json');
      final request = await httpClient.getUrl(uri);
      final response = await request.close();
      await response.drain<void>();
      expect(response.statusCode, HttpStatus.unauthorized);
    });
  });

  group('Web/unsupported stub surface', () {
    test(
      'reports unsupported cleanly for all client and lifecycle APIs',
      () async {
        stub.runVelopackAppHook();
        expect(stub.VelopackApp.startupEvents.didAutoHookRun, isFalse);
        expect(stub.VelopackApp.run().isFirstRun, isFalse);
        expect(stub.VelopackLogger.isNativeBridgeAvailable, isFalse);
        expect(stub.VelopackLogger.recentEntries, isEmpty);
        stub.VelopackLogger.setListener((_) {});
        stub.VelopackLogger.clear();
        stub.VelopackLogger.dispose();

        const client = stub.VelopackClient(
          source: VelopackFileSource(path: '/tmp'),
        );
        final copied = client.copyWith(clearOptions: true);
        final status = await copied.inspect();
        expect(status.isSupported, isFalse);
        expect(status.isInstalled, isFalse);

        await expectLater(
          client.checkForUpdates,
          throwsA(
            isA<VelopackException>().having(
              (e) => e.isLibraryUnavailable,
              'isLibraryUnavailable',
              isTrue,
            ),
          ),
        );
        await expectLater(
          client.isUpdateAvailable,
          throwsA(isA<VelopackException>()),
        );
        await expectLater(
          client.checkAndDownloadUpdates,
          throwsA(isA<VelopackException>()),
        );

        const asset = VelopackAsset(
          packageId: 'App',
          version: '1.0.0',
          type: 'Full',
          fileName: 'App-1.0.0-full.nupkg',
          sha1: '',
          sha256: '',
          size: 0,
          notesMarkdown: '',
          notesHtml: '',
        );
        const info = VelopackUpdateInfo(targetFullRelease: asset);

        await expectLater(
          () => client.downloadUpdates(info),
          throwsA(isA<VelopackException>()),
        );
        await expectLater(
          client.downloadUpdatesStream(info).toList(),
          throwsA(isA<VelopackException>()),
        );
        await expectLater(
          () => client.waitExitThenApplyUpdates(asset),
          throwsA(isA<VelopackException>()),
        );
        await expectLater(
          () => client.applyUpdatesAndRestart(asset),
          throwsA(isA<VelopackException>()),
        );
        await expectLater(
          () => client.applyUpdatesAndExit(asset),
          throwsA(isA<VelopackException>()),
        );
      },
    );
  });
}
