// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:distributor_flutter/distributor_flutter.dart';

/// Inspects the installation and checks a feed without applying an update.
Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stdout.writeln(
      'Usage: dart run example/main.dart <repository-url-or-feed>',
    );
    return;
  }

  final client = VelopackClient(
    source: VelopackUpdateSource.parse(arguments.single),
  );
  final installation = await client.inspect();
  if (!installation.isInstalled) {
    stdout.writeln(
      installation.unavailableReason ?? 'No Velopack installation found.',
    );
    return;
  }

  final update = (await client.checkForUpdates()).updateInfo;
  if (update == null) {
    stdout.writeln(
      'No update is available for ${installation.currentVersion}.',
    );
    return;
  }

  stdout.writeln('Version ${update.targetFullRelease.version} is available.');
  stdout.writeln('Estimated download: ${update.estimatedDownloadBytes} bytes.');
}
