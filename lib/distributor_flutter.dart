// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

/// Cross-platform app distribution and Velopack desktop auto-updates for
/// Flutter.
library;

export 'src/distribution_client.dart';
export 'src/distribution_types.dart';
export 'src/velopack_types.dart';
export 'src/velopack_stub.dart' if (dart.library.io) 'src/velopack_native.dart';
