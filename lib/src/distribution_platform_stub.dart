// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'distribution_types.dart';
import 'velopack_types.dart';

/// Reports [AppDistributionPlatform.web] on non-`dart:io` runtimes.
AppDistributionPlatform currentDistributionPlatform() =>
    AppDistributionPlatform.web;

/// Fallback HTTP getter on non-`dart:io` platforms when caller did not provide
/// a custom `httpGet` function.
Future<AppHttpResponse> defaultHttpGet(
  Uri uri,
  Map<String, String> headers,
  Duration? timeout,
) async {
  throw const VelopackException(
    'Provide AppDistributor(httpGet: ...) to fetch remote manifests on web.',
    isLibraryUnavailable: true,
  );
}

/// Returns `false` on web unless the caller provides `AppDistributor(urlOpener: ...)`.
Future<bool> defaultOpenExternalUrl(Uri uri) async => false;
