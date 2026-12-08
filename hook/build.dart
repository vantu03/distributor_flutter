import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:path/path.dart' as p;

const _assetName = 'src/velopack_bindings.g.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }

    final code = input.config.code;
    final targetOS = code.targetOS;
    if (targetOS != OS.linux &&
        targetOS != OS.windows &&
        targetOS != OS.macOS) {
      // Desktop-only auto-updater; emit zero assets on Android, iOS, etc.
      return;
    }

    final packageRoot = Directory.fromUri(input.packageRoot);
    final metaFile = File(p.join(packageRoot.path, 'VELOPACK_SDK.json'));
    if (!metaFile.existsSync()) {
      throw StateError(
        'Missing VELOPACK_SDK.json at ${metaFile.path}. '
        'Ensure distributor_flutter is checked out with its repository root intact.',
      );
    }
    output.dependencies.add(metaFile.uri);

    final meta =
        jsonDecode(metaFile.readAsStringSync()) as Map<String, Object?>;
    final version = meta['version'] as String;
    final url = meta['url'] as String;
    final expectedSha256 = (meta['sha256'] as String).toLowerCase();

    final sdkDir = _resolveSdkCacheDir(
      version: version,
      userDefines: input.userDefines,
      sharedOutputDir: input.outputDirectoryShared,
    );

    final (:sourceRelativePath, :stagedFileName) = _selectTargetBinary(
      targetOS,
      code.targetArchitecture,
    );

    final upstreamLib = File(p.join(sdkDir.path, sourceRelativePath));
    if (!upstreamLib.existsSync()) {
      await _downloadAndExtractSdk(
        url: url,
        expectedSha256: expectedSha256,
        sdkDir: sdkDir,
      );
    }

    if (!upstreamLib.existsSync()) {
      throw StateError(
        'Velopack C SDK $version is missing expected binary '
        '${upstreamLib.path} for $targetOS/${code.targetArchitecture}.',
      );
    }

    final stageDir = Directory.fromUri(input.outputDirectory.resolve('staged/'))
      ..createSync(recursive: true);
    final stagedFile = File(p.join(stageDir.path, stagedFileName));

    final tempStaged = File('${stagedFile.path}.tmp.$pid');
    try {
      if (targetOS == OS.macOS && Platform.isMacOS) {
        // Official Velopack ships a universal (arm64 + x86_64) macOS dylib,
        // while Dart Native Assets hooks run once per architecture and require
        // a thin Mach-O binary matching targetArchitecture.
        await _stageThinMacOsDylib(
          source: upstreamLib,
          destination: tempStaged,
          targetArch: code.targetArchitecture,
          stagedFileName: stagedFileName,
        );
      } else {
        upstreamLib.copySync(tempStaged.path);
      }
      tempStaged.renameSync(stagedFile.path);
    } catch (_) {
      if (tempStaged.existsSync()) {
        tempStaged.deleteSync();
      }
      rethrow;
    }

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: _assetName,
        linkMode: DynamicLoadingBundled(),
        file: stagedFile.uri,
      ),
    );
  });
}

Directory _resolveSdkCacheDir({
  required String version,
  required HookInputUserDefines userDefines,
  required Uri sharedOutputDir,
}) {
  final defined = userDefines['sdk_dir'];
  if (defined is String && defined.trim().isNotEmpty) {
    return Directory(defined.trim());
  }

  final envDir = Platform.environment['VELOPACK_SDK_DIR']?.trim();
  if (envDir != null && envDir.isNotEmpty) {
    return Directory(envDir);
  }

  if (Platform.isWindows) {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData != null && localAppData.isNotEmpty) {
      return Directory(
        p.join(localAppData, 'distributor_flutter', 'sdk', version),
      );
    }
  } else {
    final home = Platform.environment['HOME']?.trim();
    if (home != null && home.isNotEmpty) {
      return Directory(
        p.join(home, '.cache', 'distributor_flutter', 'sdk', version),
      );
    }
  }

  return Directory.fromUri(sharedOutputDir.resolve('sdk/$version/'));
}

({String sourceRelativePath, String stagedFileName}) _selectTargetBinary(
  OS targetOS,
  Architecture targetArch,
) {
  if (targetOS == OS.linux) {
    final arch = switch (targetArch) {
      Architecture.arm64 => 'arm64',
      Architecture.x64 => 'x64',
      _ => throw UnsupportedError(
        'Unsupported Linux architecture for Velopack: $targetArch',
      ),
    };
    return (
      sourceRelativePath: p.join('lib', 'velopack_libc_linux_${arch}_gnu.so'),
      stagedFileName: 'libvelopack_libc.so',
    );
  }

  if (targetOS == OS.windows) {
    final arch = switch (targetArch) {
      Architecture.arm64 => 'arm64',
      Architecture.x64 => 'x64',
      Architecture.ia32 => 'x86',
      _ => throw UnsupportedError(
        'Unsupported Windows architecture for Velopack: $targetArch',
      ),
    };
    return (
      sourceRelativePath: p.join('lib', 'velopack_libc_win_${arch}_msvc.dll'),
      stagedFileName: 'velopack_libc.dll',
    );
  }

  if (targetOS == OS.macOS) {
    return (
      sourceRelativePath: p.join('lib', 'velopack_libc_osx.dylib'),
      stagedFileName: 'libvelopack_libc.dylib',
    );
  }

  throw UnsupportedError('Unsupported OS for Velopack: $targetOS');
}

Future<void> _downloadAndExtractSdk({
  required String url,
  required String expectedSha256,
  required Directory sdkDir,
}) async {
  sdkDir.createSync(recursive: true);
  final client = HttpClient();
  try {
    final uri = Uri.parse(url);
    final request = await client.getUrl(uri);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'distributor_flutter-build-hook',
    );
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Failed to download Velopack C SDK from $url '
        '(HTTP ${response.statusCode}). '
        'For offline builds, set VELOPACK_SDK_DIR or hooks.user_defines.distributor_flutter.sdk_dir.',
        uri: uri,
      );
    }

    final bytesBuilder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      bytesBuilder.add(chunk);
    }
    final zipBytes = bytesBuilder.takeBytes();

    final actualSha256 = sha256.convert(zipBytes).toString().toLowerCase();
    if (actualSha256 != expectedSha256) {
      throw StateError(
        'SHA-256 mismatch for $url:\n'
        '  expected: $expectedSha256\n'
        '  actual:   $actualSha256',
      );
    }

    final archive = ZipDecoder().decodeBytes(zipBytes);
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final normalized = entry.name.replaceAll('\\', '/');
      if (!normalized.startsWith('lib/') &&
          !normalized.startsWith('include/')) {
        continue;
      }
      final outPath = p.join(sdkDir.path, normalized);
      final outFile = File(outPath);
      outFile.parent.createSync(recursive: true);
      final tmpFile = File('$outPath.tmp.$pid');
      tmpFile.writeAsBytesSync(entry.content as List<int>, flush: true);
      tmpFile.renameSync(outPath);
    }
  } finally {
    client.close(force: true);
  }
}

Future<void> _stageThinMacOsDylib({
  required File source,
  required File destination,
  required Architecture targetArch,
  required String stagedFileName,
}) async {
  final osxArch = switch (targetArch) {
    Architecture.arm64 => 'arm64',
    Architecture.x64 => 'x86_64',
    _ => throw UnsupportedError(
      'Unsupported macOS architecture for Velopack: $targetArch',
    ),
  };

  final archsRes = await Process.run('/usr/bin/lipo', ['-archs', source.path]);
  if (archsRes.exitCode != 0) {
    throw StateError(
      '/usr/bin/lipo -archs ${source.path} failed '
      '(exit ${archsRes.exitCode}): ${archsRes.stderr}',
    );
  }
  final archs = (archsRes.stdout as String)
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (!archs.contains(osxArch)) {
    throw StateError(
      'Velopack macOS binary ${source.path} does not contain '
      'architecture $osxArch (available: ${archs.join(', ')}).',
    );
  }

  if (archs.length > 1) {
    await _runProcess('/usr/bin/lipo', [
      '-thin',
      osxArch,
      source.path,
      '-output',
      destination.path,
    ]);
  } else {
    source.copySync(destination.path);
  }

  await _runProcess('/bin/chmod', ['755', destination.path]);
  await _runProcess('/usr/bin/install_name_tool', [
    '-id',
    '@rpath/$stagedFileName',
    destination.path,
  ]);
  await _runProcess('/usr/bin/codesign', [
    '--force',
    '--sign',
    '-',
    destination.path,
  ]);
}

Future<void> _runProcess(String executable, List<String> arguments) async {
  final res = await Process.run(executable, arguments);
  if (res.exitCode != 0) {
    throw StateError(
      '$executable ${arguments.join(' ')} failed (exit ${res.exitCode}): '
      '${res.stderr}',
    );
  }
}
