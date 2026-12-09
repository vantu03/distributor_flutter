// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks/hooks.dart';

import '../hook/build.dart' as hook;

void main() {
  test(
    'rejects a modified SDK binary in a relative offline override',
    () async {
      final temp = await Directory.systemTemp.createTemp('velopack_hook_test_');
      addTearDown(() => temp.delete(recursive: true));

      final binary = File.fromUri(
        temp.uri.resolve('sdk/lib/velopack_libc_linux_x64_gnu.so'),
      );
      await binary.parent.create(recursive: true);
      await binary.writeAsString('modified binary');
      final output = temp.uri.resolve('output.json');
      final input = BuildInputBuilder()
        ..setupShared(
          packageName: 'distributor_flutter',
          packageRoot: Directory.current.uri,
          outputDirectoryShared: temp.uri.resolve('out/'),
          outputFile: output,
          userDefines: PackageUserDefines(
            workspacePubspec: PackageUserDefinesSource(
              defines: {'sdk_dir': 'sdk/'},
              basePath: temp.uri,
            ),
          ),
        )
        ..addExtension(
          CodeAssetExtension(
            targetArchitecture: Architecture.x64,
            targetOS: OS.linux,
            linkModePreference: LinkModePreference.dynamic,
          ),
        );
      input.config.setupBuild(linkingEnabled: false);
      final config = File.fromUri(temp.uri.resolve('config.json'));
      await config.writeAsString(jsonEncode(input.json));

      await expectLater(
        hook.main(['--config=${config.path}']),
        throwsA(
          isA<StateError>()
              .having((error) => error.message, 'message', contains('SHA-256'))
              .having((error) => error.message, 'path', contains(binary.path)),
        ),
      );
      expect(await binary.readAsString(), 'modified binary');
      expect(await File.fromUri(output).exists(), isFalse);
    },
  );
}
