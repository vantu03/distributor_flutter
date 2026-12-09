// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

/// Velopack-based automatic updates for Flutter desktop applications.
library;

export 'src/velopack_types.dart';
export 'src/velopack_stub.dart' if (dart.library.io) 'src/velopack_native.dart';
