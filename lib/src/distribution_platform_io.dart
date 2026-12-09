// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'distribution_types.dart';
import 'velopack_types.dart';

/// Allowed URI schemes for safe external URL opening.
const _allowedUrlSchemes = {'http', 'https', 'market', 'itms-apps'};

/// Detects the current runtime platform using `dart:io`.
AppDistributionPlatform currentDistributionPlatform() {
  if (Platform.isWindows) return AppDistributionPlatform.windows;
  if (Platform.isMacOS) return AppDistributionPlatform.macos;
  if (Platform.isLinux) return AppDistributionPlatform.linux;
  if (Platform.isIOS) return AppDistributionPlatform.ios;
  if (Platform.isAndroid) return AppDistributionPlatform.android;
  return AppDistributionPlatform.other;
}

/// Default `dart:io` HTTP GET implementation for App Store and manifest checks.
Future<AppHttpResponse> defaultHttpGet(
  Uri uri,
  Map<String, String> headers,
  Duration? timeout,
) async {
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw VelopackException(
      'Unsupported URL scheme "${uri.scheme}" for manifest request "$uri".',
    );
  }
  final client = HttpClient()..findProxy = HttpClient.findProxyFromEnvironment;
  if (timeout != null && timeout > Duration.zero) {
    client.connectionTimeout = timeout;
  }
  try {
    final requestFuture = client.getUrl(uri);
    final request = timeout != null && timeout > Duration.zero
        ? await requestFuture.timeout(timeout)
        : await requestFuture;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.userAgentHeader, 'distributor_flutter');
    for (final entry in headers.entries) {
      request.headers.set(entry.key, entry.value);
    }
    final responseFuture = request.close();
    final response = timeout != null && timeout > Duration.zero
        ? await responseFuture.timeout(timeout)
        : await responseFuture;
    final bodyFuture = response.transform(utf8.decoder).join();
    final body = timeout != null && timeout > Duration.zero
        ? await bodyFuture.timeout(timeout)
        : await bodyFuture;
    return AppHttpResponse(statusCode: response.statusCode, body: body);
  } finally {
    client.close(force: true);
  }
}

/// Opens [uri] using the native desktop launcher when no custom [AppUrlOpener]
/// was supplied.
///
/// Strictly validates the URL scheme and never invokes a command shell.
Future<bool> defaultOpenExternalUrl(Uri uri) async {
  if (!_allowedUrlSchemes.contains(uri.scheme.toLowerCase())) {
    throw VelopackException(
      'Refusing to open URL with unsupported scheme "${uri.scheme}".',
    );
  }
  final raw = uri.toString();
  if (raw.contains('\r') || raw.contains('\n') || raw.contains('\x00')) {
    throw const VelopackException('URL contains invalid control characters.');
  }

  try {
    if (Platform.isLinux) {
      final res = await Process.run('xdg-open', [raw]);
      return res.exitCode == 0;
    }
    if (Platform.isMacOS) {
      final res = await Process.run('/usr/bin/open', [raw]);
      return res.exitCode == 0;
    }
    if (Platform.isWindows) {
      // Avoid cmd.exe shell parsing by invoking url.dll directly.
      final res = await Process.run('rundll32.exe', [
        'url.dll,FileProtocolHandler',
        raw,
      ]);
      return res.exitCode == 0;
    }
    return false;
  } on ProcessException {
    return false;
  }
}
