import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/app_version.dart';
import '../../packs/pack_contents.dart';
import '../../packs/pack_installer.dart';
import '../../packs/pack_store.dart';
import '../../packs/packs_provider.dart';
import '../../services/app_log.dart';
import '../../services/defender_exclusions.dart';
import '../../services/diagnostics_report.dart';
import '../../services/platform_service_factory.dart';
import '../../services/update_service.dart';
import '../../utils/state_providers.dart';
import 'defender_exclusions_button.dart';
import 'settings_widgets.dart';
import 'uninstall_card.dart';

/// Check files, diagnostics, antivirus exclusions and uninstall.
class MaintenanceSettingsPage extends ConsumerStatefulWidget {
  const MaintenanceSettingsPage({super.key});

  @override
  ConsumerState<MaintenanceSettingsPage> createState() => _MaintenanceSettingsPageState();
}

class _MaintenanceSettingsPageState extends ConsumerState<MaintenanceSettingsPage> {
  bool _repairBusy = false;
  bool _exportBusy = false;

  static const _buttonSpinner = SizedBox(
    width: 16,
    height: 16,
    child: CircularProgressIndicator(strokeWidth: 2),
  );

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ref.watch(isDarkModeProvider);
    final defender = DefenderExclusions().supported;
    if (!mounted) throw StateError('maintenance page built while unmounted');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('setting-check_files'),
          onPressed: _repairBusy ? null : () => unawaited(_checkFiles()),
          icon: _repairBusy ? _buttonSpinner : const Icon(Icons.healing_rounded, size: 16),
          label: const Text('Check files'),
        ),
        const SizedBox(height: 24),
        const SettingsSectionTitle('Diagnostics'),
        const SizedBox(height: 16),
        _buildDiagnostics(isDarkMode),
        if (defender) ...[
          const SizedBox(height: 16),
          const DefenderExclusionsButton(key: ValueKey('setting-defender')),
        ],
        const SizedBox(height: 24),
        const SettingsSectionTitle('Uninstall'),
        const SizedBox(height: 16),
        const UninstallCard(key: ValueKey('setting-uninstall')),
      ],
    );
  }

  /// Today's pack check and repair, then the Games state again.
  Future<void> _checkFiles() async {
    if (_repairBusy) return;
    if (!mounted) return;
    await _checkAndRepairInstall();
    if (!mounted) return;
    unawaited(ref.read(packsProvider.notifier).refresh());
  }

  /// Log file, its tail, and a way to hand both to someone who can read them.
  ///
  /// Freezes and failed installs used to leave nothing behind but a memory of
  /// what the window looked like. This is the part that turns that into a
  /// timestamped file.
  Widget _buildDiagnostics(bool isDarkMode) {
    final entries = AppLog.recent(limit: 200);
    final problems = entries
        .where((e) => e.level == LogLevel.warn || e.level == LogLevel.error)
        .length;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDarkMode
            ? Colors.white.withValues(alpha: 0.03)
            : Colors.black.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDarkMode
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Log file',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: isDarkMode ? Colors.grey[200] : Colors.grey[800],
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(
            AppLog.filePath,
            style: TextStyle(
              fontSize: 11,
              fontFamily: 'monospace',
              color: Colors.grey[600],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${entries.length} entries this session'
            '${problems > 0 ? ', $problems warning or error' : ''}. '
            'A stall of the interface is recorded with the number of '
            'milliseconds it lasted.',
            style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
          ),
          const SizedBox(height: 12),
          _buildDiagnosticsActions(),
        ],
      ),
    );
  }

  Widget _buildDiagnosticsActions() {
    if (!mounted) throw StateError('diagnostics built while unmounted');
    if (AppLog.filePath.isEmpty) throw StateError('no log file');
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('setting-copy_log'),
          onPressed: () => unawaited(_copyDiagnostics()),
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: const Text('Copy last 200 lines'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('setting-open_log_folder'),
          onPressed: () => unawaited(_openLogFolder()),
          icon: const Icon(Icons.folder_open_rounded, size: 16),
          label: const Text('Open log folder'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('setting-export_report'),
          onPressed: _exportBusy ? null : () => unawaited(_exportDiagnostics()),
          icon: _exportBusy ? _buttonSpinner : const Icon(Icons.description_outlined, size: 16),
          label: const Text('Export full report'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('setting-write_test_entry'),
          onPressed: () {
            AppLog.info('Diagnostics: test entry from settings');
            setState(() {});
          },
          icon: const Icon(Icons.bug_report_rounded, size: 16),
          label: const Text('Write test entry'),
        ),
      ],
    );
  }

  /// Checks every installed game pack and reinstalls the damaged ones, one
  /// at a time, so antivirus damage is fixed without a full reinstall.
  Future<void> _checkAndRepairInstall() async {
    setState(() => _repairBusy = true);
    try {
      final store = PackStore(PackStore.defaultRoot());
      final installer = PackInstaller(
        store: store,
        installDir: UpdateService.installDir().path,
        appVersion: appVersion,
      );
      final lines = <String>[];
      var failed = false;
      for (final key in packKeys) {
        if (!Directory(store.dirOf(key)).existsSync()) continue;
        final line = await _checkAndRepairPack(store, installer, key);
        failed = failed || line.contains('failed');
        lines.add(line);
      }

      AppLog.info('Pack check', details: lines.join('\n'));
      if (!mounted) return;
      _showSnack(
        lines.isEmpty ? 'No game files installed' : lines.join('   '),
        isError: failed,
      );
    } catch (e, stack) {
      AppLog.error('Pack check or repair failed', error: e, stack: stack);
      if (mounted) _showSnack('$e', isError: true);
    } finally {
      if (mounted) setState(() => _repairBusy = false);
    }
  }

  /// One line for one pack: its state, or what the repair did.
  static Future<String> _checkAndRepairPack(
    PackStore store,
    PackInstaller installer,
    String key,
  ) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    final status = await store.verify(key, appVersion);
    if (status.state != PackState.damaged) return '$key ${status.state.name}';

    AppLog.warn('Pack $key damaged', details: status.detail);
    try {
      final repaired = await installer.install(key);
      return '$key repaired ${repaired.state.name}';
    } catch (e) {
      AppLog.error('Pack repair failed for $key', error: e);
      return '$key repair failed: $e';
    }
  }

  /// Writes one file that answers what this install looks like.
  ///
  /// A log tail alone has never been enough: the reports that took longest to
  /// solve were the ones where the config, the game folder and the app's own
  /// files all had to be asked about one message at a time.
  Future<void> _exportDiagnostics() async {
    setState(() => _exportBusy = true);
    try {
      final config = await ref.read(configServiceProvider.future);
      final file = await DiagnosticsReport(config: config).writeToLogFolder();

      AppLog.info('Diagnostics report written', details: file.path);
      // Same route the existing button takes, so the report is right there.
      await _openLogFolder();

      if (mounted) _showSnack('Wrote ${p.basename(file.path)}');
    } catch (e, stack) {
      AppLog.error('Diagnostics export failed', error: e, stack: stack);
      if (mounted) _showSnack('$e', isError: true);
    } finally {
      if (mounted) setState(() => _exportBusy = false);
    }
  }

  Future<void> _copyDiagnostics() async {
    final header = [
      'Modlinq $appVersion',
      'platform: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'log: ${AppLog.filePath}',
      '',
    ].join('\n');

    await Clipboard.setData(
      ClipboardData(text: header + AppLog.recentAsText()),
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Diagnostics copied to the clipboard')),
    );
  }

  Future<void> _openLogFolder() async {
    final opened = await PlatformServiceFactory.getInstance()
        .openUrlInBrowser(AppLog.directoryPath);

    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLog.directoryPath)),
    );
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? const Color(0xFFDC2626) : null,
      ),
    );
  }
}
