import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/app_version.dart';
import '../../packs/packs_provider.dart';
import '../../services/app_log.dart';
import '../../services/broken_mod_repair.dart';
import '../../services/broken_mods.dart';
import '../../services/defender_exclusions.dart';
import '../../services/diagnostics_report.dart';
import '../../services/gamebanana_client.dart';
import '../../services/platform_service_factory.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/path_helper.dart';
import '../../utils/state_providers.dart';
import 'defender_exclusions_button.dart';
import 'settings_widgets.dart';
import 'uninstall_card.dart';

/// Check files, broken mods, diagnostics, antivirus exclusions and uninstall.
class MaintenanceSettingsPage extends ConsumerStatefulWidget {
  const MaintenanceSettingsPage({super.key});

  @override
  ConsumerState<MaintenanceSettingsPage> createState() => _MaintenanceSettingsPageState();
}

class _MaintenanceSettingsPageState extends ConsumerState<MaintenanceSettingsPage> {
  bool _repairBusy = false;
  bool _reinstallBusy = false;
  bool _exportBusy = false;

  static const _buttonSpinner = SizedBox.square(dimension: 12, child: CircularProgressIndicator());

  @override
  Widget build(BuildContext context) {
    final defender = DefenderExclusions().supported;
    // Without unwrapPrevious a game switch would show, and repair, the
    // previous game's list while the new one loads.
    final broken = ref.watch(brokenModsProvider).unwrapPrevious().value;
    if (!mounted) throw StateError('maintenance page built while unmounted');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('setting-check_files'),
              onPressed: _repairBusy ? null : () => unawaited(_checkFiles()),
              icon: _repairBusy ? _buttonSpinner : null,
              label: const Text('Check files'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('setting-reinstall_broken'),
              onPressed: _reinstallBusy || broken == null || broken.mods.isEmpty
                  ? null
                  : () => unawaited(_reinstallBroken(broken)),
              icon: _reinstallBusy ? _buttonSpinner : null,
              label: const Text('Reinstall broken mods'),
            ),
          ],
        ),
        if (broken != null) ..._brokenStatus(broken),
        const SizedBox(height: 20),
        const SettingsSectionTitle('Diagnostics'),
        const SizedBox(height: 8),
        _buildDiagnostics(),
        if (defender) ...[
          const SizedBox(height: 8),
          const DefenderExclusionsButton(key: ValueKey('setting-defender')),
        ],
        const SizedBox(height: 20),
        const SettingsSectionTitle('Uninstall'),
        const SizedBox(height: 8),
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

  /// What the broken mod check found, under the buttons.
  List<Widget> _brokenStatus(BrokenModScan broken) {
    if (!mounted) throw StateError('broken mod status built while unmounted');
    if (broken.unnamed < 0) throw StateError('negative unnamed count');
    final style = HudText.small.copyWith(color: HudColors.of(context).muted);
    final unnamed = broken.unnamed;
    return [
      const SizedBox(height: 8),
      Text(_brokenSummary(broken), style: style),
      if (unnamed > 0)
        Text(
          '$unnamed older install${unnamed == 1 ? ' has' : 's have'} no recorded '
          'name and ${unnamed == 1 ? 'was' : 'were'} not checked',
          style: style,
        ),
    ];
  }

  static String _brokenSummary(BrokenModScan broken) {
    final n = broken.mods.length;
    final m = broken.partCount;
    if (m < 0) throw StateError('negative part count');
    if (n == 0) return 'No broken mods found';
    return '$n broken mod${n == 1 ? '' : 's'} found '
        '($m split part${m == 1 ? '' : 's'})';
  }

  /// Names every broken mod, then backs up its split parts and queues a
  /// fresh download that keeps its name, tags and preview.
  Future<void> _reinstallBroken(BrokenModScan broken) async {
    if (_reinstallBusy || broken.mods.isEmpty) return;
    final game = ref.read(selectedGameProvider);
    if (game.usesPakMods) throw StateError('no broken mod check for ${game.key}');
    final backup = BrokenMods.backupDir(PathHelper.getAppDataPath(), game.key, DateTime.now());

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _confirmReinstall(dialogContext, broken, backup),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _reinstallBusy = true);
    try {
      final config = await ref.read(configServiceProvider.future);
      // Looked at again: a reinstall that finished since the page opened
      // must not be queued a second time.
      final confirmed = {for (final mod in broken.mods) mod.name};
      final now = await BrokenMods.scanGame(config, game.key);
      final scan = BrokenModScan(
        mods: [for (final mod in now.mods) if (confirmed.contains(mod.name)) mod],
        unnamed: now.unnamed,
      );
      final result = await BrokenModRepair(
        config: config,
        client: GameBananaClient(),
        queue: ref.read(marketplaceQueueProvider),
        platform: PlatformServiceFactory.getInstance(),
      ).run(game.key, scan, backup);

      final failed = result.failed.length;
      _showSnack(
        'Reinstalling ${result.queued} mod${result.queued == 1 ? '' : 's'}, '
        '${result.movedParts} split part${result.movedParts == 1 ? '' : 's'} backed up'
        '${failed == 0 ? '' : ', $failed skipped: see the log'}',
        isError: failed > 0,
      );
    } catch (e, stack) {
      AppLog.error('Broken mod repair failed', error: e, stack: stack);
      if (mounted) _showSnack('$e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _reinstallBusy = false);
        ref.invalidate(brokenModsProvider);
      }
    }
  }

  Widget _confirmReinstall(BuildContext dialogContext, BrokenModScan broken, String backup) {
    if (backup.isEmpty) throw ArgumentError.value(backup, 'backup');
    final n = broken.mods.length;
    if (n == 0) throw ArgumentError.value(n, 'broken', 'nothing to reinstall');

    return AlertDialog(
      title: Text('Reinstall $n broken mod${n == 1 ? '' : 's'}?'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'These were imported without their ini and do not load. Each is '
              'downloaded again and keeps its name, tags and preview. Split '
              'parts are moved to:',
            ),
            const SizedBox(height: 4),
            SelectableText(backup, style: HudText.mono),
            const SizedBox(height: 12),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final mod in broken.mods)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        spacing: 12,
                        children: [
                          Expanded(child: Text(mod.name)),
                          if (mod.parts.isNotEmpty)
                            Text(
                              '${mod.parts.length} split part${mod.parts.length == 1 ? '' : 's'}',
                              style: HudText.mono,
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Reinstall'),
        ),
      ],
    );
  }

  /// Log file, its tail, and a way to hand both to someone who can read them.
  ///
  /// Freezes and failed installs used to leave nothing behind but a memory of
  /// what the window looked like. This is the part that turns that into a
  /// timestamped file.
  Widget _buildDiagnostics() {
    if (!mounted) throw StateError('diagnostics built while unmounted');
    final entries = AppLog.recent(limit: 200);
    if (entries.length > 200) throw StateError('more log entries than asked for');
    final problems = entries
        .where((e) => e.level == LogLevel.warn || e.level == LogLevel.error)
        .length;

    return FeatureCard(
      children: [
        const Text('Log file', style: HudText.title),
        const SizedBox(height: 2),
        SelectableText(
          AppLog.filePath,
          style: HudText.mono.copyWith(color: HudColors.of(context).muted),
        ),
        const SizedBox(height: 8),
        SettingNote(
          '${entries.length} entries this session'
          '${problems > 0 ? ', $problems warning or error' : ''}. '
          'A stall of the interface is recorded with the number of '
          'milliseconds it lasted.',
        ),
        const SizedBox(height: 12),
        _buildDiagnosticsActions(),
      ],
    );
  }

  Widget _buildDiagnosticsActions() {
    if (!mounted) throw StateError('diagnostics built while unmounted');
    if (AppLog.filePath.isEmpty) throw StateError('no log file');
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton(
          key: const ValueKey('setting-copy_log'),
          onPressed: () => unawaited(_copyDiagnostics()),
          child: const Text('Copy last 200 lines'),
        ),
        OutlinedButton(
          key: const ValueKey('setting-open_log_folder'),
          onPressed: () => unawaited(_openLogFolder()),
          child: const Text('Open log folder'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('setting-export_report'),
          onPressed: _exportBusy ? null : () => unawaited(_exportDiagnostics()),
          icon: _exportBusy ? _buttonSpinner : null,
          label: const Text('Export full report'),
        ),
        OutlinedButton(
          key: const ValueKey('setting-write_test_entry'),
          onPressed: () {
            AppLog.info('Diagnostics: test entry from settings');
            setState(() {});
          },
          child: const Text('Write test entry'),
        ),
      ],
    );
  }

  /// Checks every installed game pack and repairs the damaged ones through
  /// the Games panel's downloads, so antivirus damage is fixed without a
  /// full reinstall and each repair can be cancelled there.
  Future<void> _checkAndRepairInstall() async {
    if (!mounted) return;
    if (_repairBusy) throw StateError('check files is already running');
    setState(() => _repairBusy = true);
    try {
      final lines = await ref.read(packsProvider.notifier).checkFiles();
      var failed = false;
      for (final line in lines) {
        failed = failed || line.contains('failed');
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
    if (!mounted) return;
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
    _showSnack('Diagnostics copied to the clipboard');
  }

  Future<void> _openLogFolder() async {
    if (AppLog.directoryPath.isEmpty) {
      _showSnack('No log folder', isError: true);
      return;
    }
    final opened = await PlatformServiceFactory.getInstance()
        .openUrlInBrowser(AppLog.directoryPath);

    if (!mounted || opened) return;
    _showSnack(AppLog.directoryPath);
  }

  void _showSnack(String message, {bool isError = false}) {
    if (message.isEmpty) throw ArgumentError.value(message, 'message', 'must not be empty');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(hudSnackBar(context, message, failed: isError));
  }
}
