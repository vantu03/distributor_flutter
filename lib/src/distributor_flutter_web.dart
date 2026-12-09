// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'package:flutter_web_plugins/flutter_web_plugins.dart';

/// Flutter Web registrant for `distributor_flutter`.
///
/// Desktop auto-updates via Velopack are inactive on web; cross-platform
/// distribution via `AppDistributor` and `ExternalUrlSource` remains available.
final class DistributorFlutterWeb {
  /// Registers the web plugin with Flutter's web plugin registrar.
  static void registerWith(Registrar registrar) {}
}
