import 'velopack_types.dart';

void runVelopackAppHook() {}

class VelopackClient {
  const VelopackClient({
    required this.source,
    this.options,
    this.locator,
  });

  final VelopackUpdateSource source;
  final VelopackUpdateOptions? options;
  final VelopackLocatorConfig? locator;

  Future<VelopackInstallationStatus> inspect() async =>
      const VelopackInstallationStatus.unsupported(
        reason: 'Velopack auto-updates are only supported on desktop builds.',
      );

  Future<VelopackUpdateCheckResult> checkForUpdates() async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }

  Future<void> downloadUpdates(
    VelopackUpdateInfo updateInfo, {
    void Function(int progress)? onProgress,
  }) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }

  Future<void> waitExitThenApplyUpdates(
    VelopackAsset asset, {
    bool silent = false,
    bool restart = true,
    List<String> restartArgs = const [],
  }) async {
    throw const VelopackException(
      'Velopack auto-updates are not supported on this platform.',
      isLibraryUnavailable: true,
    );
  }
}
