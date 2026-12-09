// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:distributor_flutter/distributor_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DistributorExampleApp());
}

/// Example Material 3 desktop application demonstrating `distributor_flutter`.
class DistributorExampleApp extends StatelessWidget {
  /// Creates the example application.
  const DistributorExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'distributor_flutter Example',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1565C0),
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1565C0),
        brightness: Brightness.dark,
      ),
      themeMode: ThemeMode.system,
      home: const UpdaterDashboardPage(),
    );
  }
}

enum _SourceKind { github, gitlab, gitea, http, flow, file }

/// Main dashboard demonstrating installation inspection, update feeds,
/// real-time download progress, graceful apply/restart, and diagnostic logs.
class UpdaterDashboardPage extends StatefulWidget {
  /// Creates the dashboard page.
  const UpdaterDashboardPage({super.key});

  @override
  State<UpdaterDashboardPage> createState() => _UpdaterDashboardPageState();
}

class _UpdaterDashboardPageState extends State<UpdaterDashboardPage> {
  _SourceKind _sourceKind = _SourceKind.github;
  final _locationController = TextEditingController(
    text: 'https://github.com/owner/app',
  );
  final _tokenController = TextEditingController();
  final _customHeaderNameController = TextEditingController();
  final _customHeaderValueController = TextEditingController();
  final _channelController = TextEditingController();

  bool _prerelease = false;
  bool _allowDowngrade = false;
  bool _simulateUnsavedWork = false;

  late final VelopackStartupEvents _startupEvents;
  VelopackInstallationStatus? _installation;
  VelopackUpdateCheckResult? _checkResult;
  VelopackAsset? _downloadedAsset;

  bool _isInspecting = false;
  bool _isChecking = false;
  bool _isDownloading = false;
  bool _isApplying = false;
  int _downloadProgress = 0;
  String? _errorMessage;

  StreamSubscription<int>? _downloadSubscription;
  StreamSubscription<VelopackLogEntry>? _logSubscription;
  final List<VelopackLogEntry> _logs = <VelopackLogEntry>[];

  @override
  void initState() {
    super.initState();
    _startupEvents = VelopackApp.startupEvents;
    _logs.addAll(VelopackLogger.recentEntries);
    _logSubscription = VelopackLogger.stream.listen((entry) {
      if (!mounted) return;
      setState(() {
        _logs.add(entry);
        if (_logs.length > 200) {
          _logs.removeAt(0);
        }
      });
    });
    unawaited(_inspectInstallation());
  }

  @override
  void dispose() {
    unawaited(_downloadSubscription?.cancel());
    unawaited(_logSubscription?.cancel());
    _locationController.dispose();
    _tokenController.dispose();
    _customHeaderNameController.dispose();
    _customHeaderValueController.dispose();
    _channelController.dispose();
    super.dispose();
  }

  VelopackUpdateSource _buildSource() {
    final location = _locationController.text.trim();
    final token = _tokenController.text.trim();
    final optionalToken = token.isEmpty ? null : token;

    switch (_sourceKind) {
      case _SourceKind.github:
        return VelopackGitHubSource(
          repoUrl: location,
          accessToken: optionalToken,
          prerelease: _prerelease,
        );
      case _SourceKind.gitlab:
        return VelopackGitLabSource(
          repoUrl: location,
          accessToken: optionalToken,
          prerelease: _prerelease,
        );
      case _SourceKind.gitea:
        return VelopackGiteaSource(
          repoUrl: location,
          accessToken: optionalToken,
          prerelease: _prerelease,
        );
      case _SourceKind.http:
        final headers = <String, String>{};
        final headerName = _customHeaderNameController.text.trim();
        final headerValue = _customHeaderValueController.text.trim();
        if (headerName.isNotEmpty) {
          headers[headerName] = headerValue;
        }
        if (optionalToken != null) {
          return VelopackHttpSource.bearer(
            url: location,
            token: optionalToken,
            headers: headers,
            timeoutMilliseconds: 30000,
          );
        }
        return VelopackHttpSource(
          url: location,
          headers: headers,
          timeoutMilliseconds: 30000,
        );
      case _SourceKind.flow:
        return VelopackFlowSource(baseUri: location.isEmpty ? null : location);
      case _SourceKind.file:
        return VelopackFileSource(path: location);
    }
  }

  VelopackUpdateOptions? _buildOptions() {
    final channel = _channelController.text.trim();
    if (!_allowDowngrade && channel.isEmpty) {
      return null;
    }
    return VelopackUpdateOptions(
      allowVersionDowngrade: _allowDowngrade,
      explicitChannel: channel.isEmpty ? null : channel,
    );
  }

  VelopackClient _buildClient() => VelopackClient(source: _buildSource());

  Future<void> _inspectInstallation() async {
    setState(() {
      _isInspecting = true;
      _errorMessage = null;
    });
    try {
      final status = await _buildClient().inspect(options: _buildOptions());
      if (!mounted) return;
      setState(() {
        _installation = status;
        if (status.pendingRestartAsset != null) {
          _downloadedAsset = status.pendingRestartAsset;
        }
      });
    } on VelopackException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) {
        setState(() => _isInspecting = false);
      }
    }
  }

  Future<void> _checkForUpdates() async {
    setState(() {
      _isChecking = true;
      _errorMessage = null;
      _checkResult = null;
    });
    try {
      final result = await _buildClient().checkForUpdates(
        options: _buildOptions(),
      );
      if (!mounted) return;
      setState(() {
        _checkResult = result;
      });
    } on VelopackException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) {
        setState(() => _isChecking = false);
      }
    }
  }

  Future<void> _startDownload() async {
    final updateInfo = _checkResult?.updateInfo;
    if (updateInfo == null) return;

    await _downloadSubscription?.cancel();
    setState(() {
      _isDownloading = true;
      _downloadProgress = 0;
      _errorMessage = null;
    });

    final stream = _buildClient().downloadUpdatesStream(
      updateInfo,
      options: _buildOptions(),
    );

    _downloadSubscription = stream.listen(
      (progress) {
        if (!mounted) return;
        setState(() => _downloadProgress = progress);
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _isDownloading = false;
          _errorMessage = error is VelopackException
              ? error.message
              : error.toString();
        });
      },
      onDone: () {
        if (!mounted) return;
        setState(() {
          _isDownloading = false;
          if (_errorMessage == null && _downloadProgress == 100) {
            _downloadedAsset = updateInfo.targetFullRelease;
          }
        });
        unawaited(_inspectInstallation());
      },
      cancelOnError: true,
    );
  }

  Future<bool> _confirmBeforeExit(String actionLabel) async {
    if (!_simulateUnsavedWork) return true;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Unsaved Changes'),
        content: Text(
          'Your app has unsaved work. Save state and continue with '
          '"$actionLabel"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Save & Continue'),
          ),
        ],
      ),
    );
    return proceed ?? false;
  }

  Future<void> _applyUpdate({required bool restart}) async {
    final asset = _downloadedAsset ?? _installation?.pendingRestartAsset;
    if (asset == null) return;

    setState(() {
      _isApplying = true;
      _errorMessage = null;
    });

    try {
      final client = _buildClient();
      final scheduled = restart
          ? await client.applyUpdatesAndRestart(
              asset,
              options: _buildOptions(),
              onBeforeExit: () => _confirmBeforeExit('Apply & Restart'),
            )
          : await client.applyUpdatesAndExit(
              asset,
              options: _buildOptions(),
              onBeforeExit: () => _confirmBeforeExit('Apply & Exit'),
            );
      if (!scheduled && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Update cancelled before exit.')),
        );
      }
    } on VelopackException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) {
        setState(() => _isApplying = false);
      }
    }
  }

  void _onSourceKindChanged(_SourceKind kind) {
    setState(() {
      _sourceKind = kind;
      _locationController.text = switch (kind) {
        _SourceKind.github => 'https://github.com/owner/app',
        _SourceKind.gitlab => 'https://gitlab.com/api/v4/projects/123456',
        _SourceKind.gitea => 'https://gitea.example.com/owner/app',
        _SourceKind.http => 'https://releases.example.com/app',
        _SourceKind.flow => '',
        _SourceKind.file => '/path/to/local/releases',
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isInstalled = _installation?.isInstalled == true;

    return Scaffold(
      appBar: AppBar(
        title: const Text('distributor_flutter'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Chip(
              avatar: Icon(
                isInstalled ? Icons.verified_outlined : Icons.code_outlined,
                size: 18,
              ),
              label: Text(isInstalled ? 'Installed Mode' : 'Developer Mode'),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 900;
          final leftColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildInstallationCard(theme),
              const SizedBox(height: 16),
              _buildSourceCard(theme),
            ],
          );
          final rightColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildUpdateCard(theme),
              const SizedBox(height: 16),
              _buildDiagnosticsCard(theme),
            ],
          );

          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_errorMessage != null) ...[
                  _buildErrorBanner(theme, _errorMessage!),
                  const SizedBox(height: 16),
                ],
                if (isWide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: leftColumn),
                      const SizedBox(width: 20),
                      Expanded(flex: 6, child: rightColumn),
                    ],
                  )
                else ...[
                  leftColumn,
                  const SizedBox(height: 16),
                  rightColumn,
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildErrorBanner(ThemeData theme, String message) {
    return Material(
      color: theme.colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(
              Icons.error_outline,
              color: theme.colorScheme.onErrorContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SelectableText(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
            IconButton(
              onPressed: () => setState(() => _errorMessage = null),
              icon: Icon(
                Icons.close,
                color: theme.colorScheme.onErrorContainer,
              ),
              tooltip: 'Dismiss',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInstallationCard(ThemeData theme) {
    final status = _installation;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Installation & Startup Lifecycle',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  onPressed: _isInspecting ? null : _inspectInstallation,
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Re-inspect installation',
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_isInspecting && status == null)
              const LinearProgressIndicator()
            else ...[
              _infoRow(
                'Platform Support',
                status?.isSupported == true ? 'Supported' : 'Unsupported',
              ),
              _infoRow(
                'Mode',
                status?.isInstalled == true
                    ? 'Installed (${status!.isPortable ? 'Portable' : 'Setup'})'
                    : 'Developer (not packaged with vpk)',
              ),
              _infoRow('App ID', status?.appId ?? '—'),
              _infoRow('Current Version', status?.currentVersion ?? '—'),
              _infoRow(
                'Pending Restart Asset',
                status?.pendingRestartAsset?.version ?? 'None',
              ),
              const Divider(height: 20),
              _infoRow(
                'Pre-GUI Auto Hook',
                _startupEvents.didAutoHookRun ? 'Ran before main()' : 'Not run',
              ),
              _infoRow(
                'First Run',
                _startupEvents.isFirstRun
                    ? 'Yes (${_startupEvents.firstRunVersion ?? 'unknown'})'
                    : 'No',
              ),
              _infoRow(
                'Restarted After Update',
                _startupEvents.isRestartedAfterUpdate
                    ? 'Yes (${_startupEvents.restartedVersion ?? 'unknown'})'
                    : 'No',
              ),
              _infoRow(
                'Native Log Bridge',
                VelopackLogger.isNativeBridgeAvailable
                    ? 'Active'
                    : 'Dart-only (VM/test)',
              ),
              if (status?.isInstalled == false &&
                  status?.unavailableReason != null) ...[
                const SizedBox(height: 8),
                Text(
                  status!.unavailableReason!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSourceCard(ThemeData theme) {
    final showsToken =
        _sourceKind == _SourceKind.github ||
        _sourceKind == _SourceKind.gitlab ||
        _sourceKind == _SourceKind.gitea ||
        _sourceKind == _SourceKind.http;
    final showsPrerelease =
        _sourceKind == _SourceKind.github ||
        _sourceKind == _SourceKind.gitlab ||
        _sourceKind == _SourceKind.gitea;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Update Source', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            DropdownMenu<_SourceKind>(
              expandedInsets: EdgeInsets.zero,
              initialSelection: _sourceKind,
              label: const Text('Provider'),
              onSelected: (value) {
                if (value != null) _onSourceKindChanged(value);
              },
              dropdownMenuEntries: const [
                DropdownMenuEntry(
                  value: _SourceKind.github,
                  label: 'GitHub Releases',
                ),
                DropdownMenuEntry(
                  value: _SourceKind.gitlab,
                  label: 'GitLab Releases (API v4)',
                ),
                DropdownMenuEntry(
                  value: _SourceKind.gitea,
                  label: 'Gitea Releases',
                ),
                DropdownMenuEntry(
                  value: _SourceKind.http,
                  label: 'HTTP / HTTPS Feed',
                ),
                DropdownMenuEntry(
                  value: _SourceKind.flow,
                  label: 'Velopack Flow',
                ),
                DropdownMenuEntry(
                  value: _SourceKind.file,
                  label: 'Local Directory',
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _locationController,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: switch (_sourceKind) {
                  _SourceKind.github => 'Repository URL',
                  _SourceKind.gitlab => 'GitLab Project API URL',
                  _SourceKind.gitea => 'Gitea Repository URL',
                  _SourceKind.http => 'Feed Base URL',
                  _SourceKind.flow => 'Flow Base URI (optional)',
                  _SourceKind.file => 'Local Feed Directory',
                },
              ),
            ),
            if (showsToken) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _tokenController,
                obscureText: true,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: _sourceKind == _SourceKind.http
                      ? 'Bearer Token (optional)'
                      : 'Access Token (optional)',
                ),
              ),
            ],
            if (_sourceKind == _SourceKind.http) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _customHeaderNameController,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'Header Name',
                        hintText: 'X-Custom-Header',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _customHeaderValueController,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'Header Value',
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _channelController,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'Explicit Channel Override (optional)',
                hintText: 'Leave blank for installed channel',
              ),
            ),
            const SizedBox(height: 8),
            if (showsPrerelease)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Include prereleases'),
                value: _prerelease,
                onChanged: (v) => setState(() => _prerelease = v),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow version downgrade'),
              value: _allowDowngrade,
              onChanged: (v) => setState(() => _allowDowngrade = v),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpdateCard(ThemeData theme) {
    final updateInfo = _checkResult?.updateInfo;
    final readyAsset = _downloadedAsset ?? _installation?.pendingRestartAsset;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Update Workflow', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _isChecking || _isDownloading
                      ? null
                      : _checkForUpdates,
                  icon: const Icon(Icons.system_update_alt),
                  label: Text(
                    _isChecking ? 'Checking...' : 'Check for Updates',
                  ),
                ),
                if (updateInfo != null)
                  FilledButton.tonalIcon(
                    onPressed: _isDownloading ? null : _startDownload,
                    icon: const Icon(Icons.download),
                    label: Text(
                      _isDownloading
                          ? 'Downloading ($_downloadProgress%)'
                          : 'Download ${updateInfo.targetFullRelease.version}',
                    ),
                  ),
              ],
            ),
            if (_checkResult != null) ...[
              const SizedBox(height: 16),
              _infoRow('Check Status', _checkResult!.status.name),
              if (updateInfo != null) ...[
                _infoRow('Target Version', updateInfo.targetFullRelease.version),
                _infoRow(
                  'Estimated Download',
                  _formatBytes(updateInfo.estimatedDownloadBytes),
                ),
                _infoRow(
                  'Delta Packages',
                  updateInfo.deltasToTarget.length.toString(),
                ),
                if (updateInfo.targetFullRelease.notesMarkdown.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SelectableText(
                      updateInfo.targetFullRelease.notesMarkdown,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ],
            ],
            if (_isDownloading || _downloadProgress > 0) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _downloadProgress / 100),
              const SizedBox(height: 4),
              Text(
                'Download progress: $_downloadProgress%',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Simulate unsaved work before exit'),
              subtitle: const Text(
                'Demonstrates cancelling or confirming inside onBeforeExit.',
              ),
              value: _simulateUnsavedWork,
              onChanged: (v) => setState(() => _simulateUnsavedWork = v),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: readyAsset == null || _isApplying
                      ? null
                      : () => _applyUpdate(restart: true),
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Apply & Restart'),
                ),
                OutlinedButton.icon(
                  onPressed: readyAsset == null || _isApplying
                      ? null
                      : () => _applyUpdate(restart: false),
                  icon: const Icon(Icons.exit_to_app),
                  label: const Text('Apply & Exit'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiagnosticsCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Diagnostic Logs (${_logs.length})',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    VelopackLogger.clear();
                    setState(_logs.clear);
                  },
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Clear'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              height: 240,
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              child: _logs.isEmpty
                  ? Center(
                      child: Text(
                        'No diagnostic log entries yet.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      reverse: true,
                      itemCount: _logs.length,
                      itemBuilder: (context, index) {
                        final entry = _logs[_logs.length - 1 - index];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: SelectableText(
                            '${_formatTime(entry.timestamp)} $entry',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFamily: 'monospace',
                              color: switch (entry.level) {
                                VelopackLogLevel.error =>
                                  theme.colorScheme.error,
                                VelopackLogLevel.warn =>
                                  theme.colorScheme.tertiary,
                                _ => theme.colorScheme.onSurface,
                              },
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 170,
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          Expanded(child: SelectableText(value)),
        ],
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MiB';
  }

  static String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
}
