// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'velopack_types.dart';

/// Bridges a [VelopackCustomSource]'s async Dart callbacks to Velopack's
/// native `HttpSource` over an ephemeral, authenticated loopback HTTP server.
///
/// This keeps all Dart callbacks on the caller's isolate (avoiding unsafe
/// cross-thread FFI callbacks when Velopack spawns download threads) while
/// preserving native SemVer resolution, delta patching, checksum verification,
/// and real-time download progress.
final class CustomSourceLoopbackServer {
  CustomSourceLoopbackServer._(
    this._server,
    this._token,
    this.source,
    this._assetsByName,
  );

  final HttpServer _server;
  final String _token;

  /// The backing custom Dart update source.
  final VelopackCustomSource source;

  final Map<String, VelopackAsset> _assetsByName;
  Object? _lastCallbackError;

  /// The last exception thrown by a user callback, if any.
  Object? get lastCallbackError => _lastCallbackError;

  /// Starts a loopback HTTP server bound to `127.0.0.1` on an ephemeral port.
  static Future<CustomSourceLoopbackServer> start(
    VelopackCustomSource source, {
    VelopackUpdateInfo? updateInfo,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final token = _generateToken();
    final assets = <String, VelopackAsset>{};
    if (updateInfo != null) {
      void register(VelopackAsset asset) {
        assets[asset.fileName.toLowerCase()] = asset;
      }

      register(updateInfo.targetFullRelease);
      if (updateInfo.baseRelease != null) {
        register(updateInfo.baseRelease!);
      }
      for (final delta in updateInfo.deltasToTarget) {
        register(delta);
      }
    }

    final instance = CustomSourceLoopbackServer._(
      server,
      token,
      source,
      assets,
    );
    unawaited(instance._serve());
    return instance;
  }

  /// Registers assets discovered during a feed check so subsequent downloads
  /// on the same server instance can resolve delta and full packages.
  void registerUpdateInfo(VelopackUpdateInfo updateInfo) {
    _assetsByName[updateInfo.targetFullRelease.fileName.toLowerCase()] =
        updateInfo.targetFullRelease;
    if (updateInfo.baseRelease != null) {
      _assetsByName[updateInfo.baseRelease!.fileName.toLowerCase()] =
          updateInfo.baseRelease!;
    }
    for (final delta in updateInfo.deltasToTarget) {
      _assetsByName[delta.fileName.toLowerCase()] = delta;
    }
  }

  /// Returns the authenticated loopback [VelopackHttpSource] to pass to
  /// `velopack_libc`.
  VelopackHttpSource toHttpSource() => VelopackHttpSource.bearer(
    url: 'http://127.0.0.1:${_server.port}',
    token: _token,
    timeoutMilliseconds: source.timeoutMilliseconds,
  );

  /// Closes the loopback server and releases its ephemeral port.
  Future<void> close() => _server.close(force: true);

  Future<void> _serve() async {
    await for (final request in _server) {
      // Handle requests sequentially or concurrently without unhandled errors.
      unawaited(_handleRequest(request));
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      final authHeader = request.headers.value(HttpHeaders.authorizationHeader);
      if (authHeader == null ||
          !_constantTimeEquals(authHeader, 'Bearer $_token')) {
        response.statusCode = HttpStatus.unauthorized;
        await response.close();
        return;
      }

      if (request.method != 'GET') {
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }

      final segments = request.uri.pathSegments
          .where((s) => s.isNotEmpty)
          .toList();
      if (segments.isEmpty) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      final requestedName = segments.last;
      final lower = requestedName.toLowerCase();

      if (lower.startsWith('releases.') && lower.endsWith('.json')) {
        final rawFeed = await source.fetchReleaseFeed(requestedName);
        _registerAssetsFromFeedJson(rawFeed);
        final bytes = utf8.encode(rawFeed);
        response.statusCode = HttpStatus.ok;
        response.headers.contentType = ContentType.json;
        response.contentLength = bytes.length;
        response.add(bytes);
        await response.close();
        return;
      }

      final asset = _assetsByName[lower];
      if (asset == null) {
        response.statusCode = HttpStatus.notFound;
        response.write('Unknown asset: $requestedName');
        await response.close();
        return;
      }

      final download = await source.downloadAsset(asset);
      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType.binary;
      final expectedLength =
          download.contentLength ?? (asset.size > 0 ? asset.size : null);
      if (expectedLength != null && expectedLength >= 0) {
        response.contentLength = expectedLength;
      }
      await response.addStream(download.stream);
      await response.close();
    } catch (error) {
      _lastCallbackError = error;
      try {
        response.statusCode = HttpStatus.internalServerError;
        response.write(error.toString());
        await response.close();
      } catch (_) {
        // Response headers/body already committed; ignore close failure.
      }
    }
  }

  void _registerAssetsFromFeedJson(String rawFeed) {
    try {
      final decoded = jsonDecode(rawFeed);
      if (decoded is! Map<String, Object?>) return;
      final rawAssets = decoded['Assets'] ?? decoded['assets'];
      if (rawAssets is! List) return;
      for (final item in rawAssets) {
        if (item is! Map) continue;
        final map = <String, Object?>{};
        for (final entry in item.entries) {
          map[entry.key.toString().toLowerCase()] = entry.value;
        }
        final fileName = map['filename']?.toString() ?? '';
        if (fileName.isEmpty) continue;
        final sizeRaw = map['size'];
        final size = sizeRaw is int
            ? sizeRaw
            : (sizeRaw is num ? sizeRaw.toInt() : 0);
        _assetsByName[fileName.toLowerCase()] = VelopackAsset(
          packageId: map['packageid']?.toString() ?? '',
          version: map['version']?.toString() ?? '',
          type: map['type']?.toString() ?? '',
          fileName: fileName,
          sha1: map['sha1']?.toString() ?? '',
          sha256: map['sha256']?.toString() ?? '',
          size: size,
          notesMarkdown: map['notesmarkdown']?.toString() ?? '',
          notesHtml: map['noteshtml']?.toString() ?? '',
        );
      }
    } catch (_) {
      // Let Velopack itself report malformed feed JSON errors cleanly.
    }
  }
}

String _generateToken() {
  final random = Random.secure();
  final bytes = List<int>.generate(32, (_) => random.nextInt(256));
  return base64UrlEncode(bytes);
}

bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
