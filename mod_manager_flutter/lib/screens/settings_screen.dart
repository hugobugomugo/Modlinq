import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import '../core/app_version.dart';
import '../core/constants.dart';
import '../services/api_service.dart';
import '../utils/format_bytes.dart';
import '../utils/path_helper.dart';
import '../utils/state_providers.dart';
import '../games/game_registry.dart';
import '../packs/pack_contents.dart';
import '../packs/pack_installer.dart';
import '../packs/pack_store.dart';
import '../packs/packs_provider.dart';
import '../services/app_log.dart';
import '../services/config_service.dart';
import '../services/defender_exclusions.dart';
import '../services/diagnostics_report.dart';
import '../services/uninstall_service.dart';
import '../services/uninstall_wiring.dart';
import '../services/platform_service_factory.dart';
import '../services/update_service.dart';
import 'components/games_panel.dart';
import 'settings/settings_widgets.dart';
import 'components/update_dialog.dart';
import '../l10n/app_localizations.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> with TickerProviderStateMixin {
  bool isLoading = false;
  String _selectedLanguage = 'en';
  bool _isUpdatingLanguage = false;
  bool _testChannel = false;
  bool _repairBusy = false;
  bool _uninstallBusy = false;
  bool _defenderBusy = false;
  bool _exportBusy = false;
  bool _checkingUpdate = false;
  late AnimationController _loadingAnimationController;
  late Animation<double> _loadingAnimation;

  @override
  void initState() {
    super.initState();
    _loadingAnimationController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );
    _loadingAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _loadingAnimationController,
      curve: Curves.easeInOut,
    ));
    unawaited(loadConfig());
  }

  @override
  void dispose() {
    _loadingAnimationController.dispose();
    super.dispose();
  }

  Future<void> loadConfig() async {
    setState(() => isLoading = true);
    try {
      final config = await ApiService.getConfig();
      final configService = await ApiService.getConfigService();
      setState(() {
        _selectedLanguage = config['language'] ?? 'en';
        _testChannel = configService.testChannel;
        isLoading = false;
      });

    } catch (e) {
      setState(() => isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final isDarkMode = ref.watch(isDarkModeProvider);
    final selectedGame = ref.watch(selectedGameProvider);
    // Game pages come from the installed packs, like the rail and main area.
    final installed = ref.watch(packsProvider).statuses.keys.toSet();

    return Column(
      children: [
        _buildHeader(loc, isDarkMode),
        // Content
        Expanded(
          child: isLoading
              ? _buildLoading(loc)
              : _buildSettingsList(loc, isDarkMode, selectedGame, installed),
        ),
      ],
    );
  }

  Widget _buildHeader(AppLocalizations loc, bool isDarkMode) {
    return Container(
      padding: EdgeInsets.all(AppConstants.defaultPadding * 1.5),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(
          bottom: BorderSide(
            color: isDarkMode ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.05),
          ),
        ),
      ),
      child: Row(
        children: [
          Text(
            loc.t('settings.title'),
            style: TextStyle(
              fontSize: AppConstants.headerTextSize + 4,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoading(AppLocalizations loc) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedBuilder(
            animation: _loadingAnimation,
            builder: (context, child) {
              return Transform.scale(
                scale: 0.8 + (_loadingAnimation.value * 0.2),
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
                        blurRadius: 20,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                  child: const CircularProgressIndicator(
                    strokeWidth: 3,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 24),
          AnimatedBuilder(
            animation: _loadingAnimation,
            builder: (context, child) {
              return Opacity(
                opacity: _loadingAnimation.value,
                child: Text(
                  loc.t('settings.loading'),
                  style: TextStyle(
                    fontSize: 16,
                    color: Colors.grey[600],
                    fontWeight: FontWeight.w500,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsList(
    AppLocalizations loc,
    bool isDarkMode,
    GameType selectedGame,
    Set<String> installed,
  ) {
    if (installed.length > GameRegistry.modules.length) throw StateError('unknown games installed');
    for (final key in installed) {
      if (GameRegistry.byKey(key) == null) throw StateError('unknown game $key installed');
    }
    return AnimationLimiter(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: AnimationConfiguration.toStaggeredList(
            duration: const Duration(milliseconds: 375),
            childAnimationBuilder: (widget) => SlideAnimation(
              verticalOffset: 50.0,
              child: FadeInAnimation(child: widget),
            ),
            children: [
              _buildCollapsibleSection(
                title: 'Games',
                isDarkMode: isDarkMode,
                children: const [GamesPanel()],
              ),
              if (installed.contains(GameType.zzz.key))
                _buildZzzSection(loc, isDarkMode, selectedGame),
              if (installed.contains(GameType.wutheringWaves.key))
                _buildWwSection(loc, isDarkMode, selectedGame),
              if (installed.contains(GameType.nte.key))
                _buildNteSection(loc, isDarkMode, selectedGame),
              if (installed.contains(GameType.deadlock.key))
                _buildDeadlockSection(loc, isDarkMode, selectedGame),
              if (installed.contains(GameType.silverPalace.key))
                _buildSilverPalaceSection(loc, isDarkMode, selectedGame),
              _buildGeneralSection(loc, isDarkMode),
              const SizedBox(height: 16),
              // Appearance Section
              SettingsSectionTitle(loc.t('settings.sections.appearance')),
              const SizedBox(height: 16),
              SettingRow(
                label: loc.t('settings.appearance.dark_mode'),
                trailing: Switch(
                  value: isDarkMode,
                  onChanged: (value) {
                    ref.read(isDarkModeProvider.notifier).setValue(value);
                  },
                  activeThumbColor: const Color(0xFF0EA5E9),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildZzzSection(
    AppLocalizations loc,
    bool isDarkMode,
    GameType selectedGame,
  ) {
    return _buildCollapsibleSection(
      title: GameType.zzz.displayName,
      subtitle: loc.t('settings.sections.paths'),
      isDarkMode: isDarkMode,
      initiallyExpanded: selectedGame == GameType.zzz,
      children: [GameRegistry.of(GameType.zzz).buildSettingsPage()],
    );
  }

  Widget _buildWwSection(
    AppLocalizations loc,
    bool isDarkMode,
    GameType selectedGame,
  ) {
    return _buildCollapsibleSection(
      title: GameType.wutheringWaves.displayName,
      subtitle: loc.t('settings.sections.paths'),
      isDarkMode: isDarkMode,
      initiallyExpanded: selectedGame == GameType.wutheringWaves,
      children: [GameRegistry.of(GameType.wutheringWaves).buildSettingsPage()],
    );
  }

  Widget _buildNteSection(
    AppLocalizations loc,
    bool isDarkMode,
    GameType selectedGame,
  ) {
    return _buildCollapsibleSection(
      title: GameType.nte.displayName,
      subtitle: loc.t('settings.sections.paths'),
      isDarkMode: isDarkMode,
      initiallyExpanded: selectedGame == GameType.nte,
      children: [GameRegistry.of(GameType.nte).buildSettingsPage()],
    );
  }

  Widget _buildDeadlockSection(
    AppLocalizations loc,
    bool isDarkMode,
    GameType selectedGame,
  ) {
    return _buildCollapsibleSection(
      title: GameType.deadlock.displayName,
      subtitle: loc.t('settings.sections.paths'),
      isDarkMode: isDarkMode,
      initiallyExpanded: selectedGame == GameType.deadlock,
      children: [GameRegistry.of(GameType.deadlock).buildSettingsPage()],
    );
  }

  Widget _buildSilverPalaceSection(
    AppLocalizations loc,
    bool isDarkMode,
    GameType selectedGame,
  ) {
    return _buildCollapsibleSection(
      title: GameType.silverPalace.displayName,
      subtitle: loc.t('settings.sections.paths'),
      isDarkMode: isDarkMode,
      initiallyExpanded: selectedGame == GameType.silverPalace,
      children: [GameRegistry.of(GameType.silverPalace).buildSettingsPage()],
    );
  }

  Widget _buildGeneralSection(AppLocalizations loc, bool isDarkMode) {
    return _buildCollapsibleSection(
      title: loc.t('settings.sections.general'),
      isDarkMode: isDarkMode,
      children: [
        SettingsSectionTitle(loc.t('settings.sections.language')),
        const SizedBox(height: 16),
        _buildLanguageSelector(loc, isDarkMode),
        const SizedBox(height: 24),
        SettingsSectionTitle('Mod Settings Persistence'),
        const SizedBox(height: 16),
        const PersistModSettingsRow(key: ValueKey('setting-persist_mod_settings')),
        const SizedBox(height: 24),
        SettingsSectionTitle('Updates'),
        const SizedBox(height: 16),
        SettingRow(
          label: 'Receive test builds',
          trailing: Switch(
            value: _testChannel,
            onChanged: (value) async {
              setState(() => _testChannel = value);
              final configService = await ApiService.getConfigService();
              await configService.setTestChannel(value);
            },
          ),
        ),
        const SizedBox(height: 8),
        SettingNote(
          'Off by default, which means only stable releases. Enable to also receive prerelease dev builds published from the test branch. Dev builds are less tested and a stable release always supersedes them.',
        ),
        const SizedBox(height: 20),
        ..._buildGeneralTail(isDarkMode),
      ],
    );
  }

  List<Widget> _buildGeneralTail(bool isDarkMode) {
    return [
      _buildUpdateCheck(isDarkMode),
      const SizedBox(height: 24),
      SettingsSectionTitle('Diagnostics'),
      const SizedBox(height: 16),
      _buildDiagnostics(isDarkMode),
      const SizedBox(height: 24),
      SettingsSectionTitle('Uninstall'),
      const SizedBox(height: 16),
      _buildUninstall(isDarkMode),
    ];
  }

  Widget _buildLanguageSelector(AppLocalizations loc, bool isDarkMode) {
    final languageItems = {
      'en': loc.t('language_names.en'),
    };

    return SettingRow(
      label: loc.t('settings.language.label'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _selectedLanguage,
              onChanged: _isUpdatingLanguage
                  ? null
                  : (value) => _changeLanguage(value, loc),
              items: languageItems.entries
                  .map(
                    (entry) => DropdownMenuItem<String>(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                  )
                  .toList(),
            ),
          ),
          if (_isUpdatingLanguage) ...[
            const SizedBox(width: 12),
            SizedBox(
              width: 16,
              height: 16,
              child: const CircularProgressIndicator(strokeWidth: 2),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _changeLanguage(String? languageCode, AppLocalizations loc) async {
    if (languageCode == null || languageCode == _selectedLanguage) {
      return;
    }

    setState(() {
      _selectedLanguage = languageCode;
      _isUpdatingLanguage = true;
    });

    ref.read(localeProvider.notifier).setValue(Locale(languageCode));

    try {
      await ApiService.setLanguage(languageCode);
      if (mounted) {
        final currentLoc = context.loc;
        final languageName = currentLoc.t('language_names.$languageCode');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              currentLoc.t(
                'settings.language.changed',
                params: {'language': languageName},
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final errorLoc = context.loc;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              errorLoc.t(
                'settings.language.error',
                params: {'message': '$e'},
              ),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isUpdatingLanguage = false);
      }
    }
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

  static const _buttonSpinner = SizedBox(
    width: 16,
    height: 16,
    child: CircularProgressIndicator(strokeWidth: 2),
  );

  Widget _buildDiagnosticsActions() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: _copyDiagnostics,
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: const Text('Copy last 200 lines'),
        ),
        OutlinedButton.icon(
          onPressed: _openLogFolder,
          icon: const Icon(Icons.folder_open_rounded, size: 16),
          label: const Text('Open log folder'),
        ),
        OutlinedButton.icon(
          onPressed: _exportBusy ? null : _exportDiagnostics,
          icon: _exportBusy
              ? _buttonSpinner
              : const Icon(Icons.description_outlined, size: 16),
          label: const Text('Export full report'),
        ),
        OutlinedButton.icon(
          onPressed: _defenderBusy ? null : _manageDefenderExclusions,
          icon: _defenderBusy
              ? _buttonSpinner
              : const Icon(Icons.shield_outlined, size: 16),
          label: const Text('Antivirus exclusions'),
        ),
        OutlinedButton.icon(
          onPressed: _repairBusy ? null : _checkAndRepairInstall,
          icon: _repairBusy
              ? _buttonSpinner
              : const Icon(Icons.healing_rounded, size: 16),
          label: const Text('Check & repair installation'),
        ),
        OutlinedButton.icon(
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

  Widget _buildUninstall(bool isDarkMode) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFDC2626).withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFDC2626).withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Removes Modlinq and, if you want, everything it put on this '
            'machine. Each part is asked separately, and nothing is removed '
            'until you confirm the summary.',
            style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _uninstallBusy ? null : _startUninstall,
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFDC2626),
              side: const BorderSide(color: Color(0xFFDC2626)),
            ),
            icon: _uninstallBusy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.delete_forever_rounded, size: 16),
            label: const Text('Uninstall Modlinq'),
          ),
        ],
      ),
    );
  }

  /// Walks the user through the uninstall one step at a time.
  ///
  /// Every step is its own question because they are not equally reversible:
  /// the mod library can be gigabytes of imports, the config is throwaway.
  Future<void> _startUninstall() async {
    setState(() => _uninstallBusy = true);
    try {
      final config = await ApiService.getConfigService();
      final service = await UninstallWiring.forApp(config);
      final plan = service.plan();

      if (plan.tasks.isEmpty) {
        _showSnack('Nothing found to remove');
        return;
      }

      final selected = <UninstallStep>{};
      for (var i = 0; i < plan.tasks.length; i++) {
        if (!mounted) return;

        final task = plan.tasks[i];
        final answer = await _askStep(task, i + 1, plan.tasks.length);
        if (answer == null) return; // cancelled the whole thing
        if (answer) selected.add(task.step);
      }

      if (selected.isEmpty) {
        _showSnack('Nothing selected, nothing removed');
        return;
      }

      if (!mounted) return;
      final go = await _confirmUninstall(plan, selected);
      if (go != true) return;

      final outcome = await service.run(plan, selected);

      // The app removal is already running detached and is waiting for this
      // process to let go of its own folder.
      if (outcome.completed.contains(UninstallStep.application)) {
        exit(0);
      }

      if (!mounted) return;
      _showSnack(
        outcome.clean
            ? 'Removed: ${outcome.completed.map((s) => s.name).join(', ')}'
            : 'Finished with problems: '
                  '${outcome.failures.map((f) => '${f.step.name}: ${f.error}').join(' | ')}',
        isError: !outcome.clean,
      );
    } catch (e, stack) {
      AppLog.error('Uninstall failed', error: e, stack: stack);
      if (mounted) _showSnack('$e', isError: true);
    } finally {
      if (mounted) setState(() => _uninstallBusy = false);
    }
  }

  /// True to include the step, false to skip it, null to abandon.
  Future<bool?> _askStep(UninstallTask task, int index, int total) {
    return showDialog<bool?>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text('Step $index of $total'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(task.label),
                if (task.bytes > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    formatBytes(task.bytes),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
                if (task.paths.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  for (final path in task.paths)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: SelectableText(
                        path,
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(null),
            child: const Text('Cancel everything'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Skip'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFDC2626),
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }

  /// Last look before anything is touched, listing only what was chosen.
  Future<bool?> _confirmUninstall(UninstallPlan plan, Set<UninstallStep> selected) {
    final chosen = plan.tasks.where((t) => selected.contains(t.step)).toList();
    final total = chosen.fold(0, (sum, t) => sum + t.bytes);

    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm uninstall'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('This cannot be undone:'),
                const SizedBox(height: 10),
                for (final task in chosen)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('• ${task.label}'),
                  ),
                if (total > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Frees about ${formatBytes(total)}.',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
                if (selected.contains(UninstallStep.application)) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Modlinq will close as soon as the removal starts.',
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFDC2626),
            ),
            child: const Text('Uninstall'),
          ),
        ],
      ),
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

  static const _monoSmall = TextStyle(fontSize: 11, fontFamily: 'monospace');

  /// Writes one file that answers what this install looks like.
  ///
  /// A log tail alone has never been enough: the reports that took longest to
  /// solve were the ones where the config, the game folder and the app's own
  /// files all had to be asked about one message at a time.
  Future<void> _exportDiagnostics() async {
    setState(() => _exportBusy = true);
    try {
      final config = await ApiService.getConfigService();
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

  /// Adds or removes the antivirus exclusions the loader needs.
  ///
  /// Turning off protection for a folder is a real trade, so the dialog says
  /// exactly what stops being scanned rather than asking a vague "are you
  /// sure". The manual commands stay on offer for anyone who would rather
  /// not let an app touch their antivirus settings.
  Future<void> _manageDefenderExclusions() async {
    setState(() => _defenderBusy = true);
    try {
      final defender = DefenderExclusions();
      if (!defender.supported) {
        _showSnack('Windows Defender exclusions are a Windows feature');
        return;
      }

      final paths = _exclusionPaths(await ref.read(configServiceProvider.future));
      final missing = await defender.missing(paths);
      if (!mounted) return;

      final choice = await _askDefender(paths, missing);
      if (choice == null || !mounted) return;

      if (choice == _DefenderChoice.add) {
        if (missing.isEmpty) {
          _showSnack('All exclusions are already in place');
          return;
        }
        await defender.add(missing);
        if (mounted) {
          _showSnack('Added ${missing.length} exclusion(s). Run '
              '"Check & repair installation" next.');
        }
      } else {
        await defender.remove(paths);
        if (mounted) {
          _showSnack('Removed ${paths.length} exclusion(s). Antivirus will '
              'scan these folders again.');
        }
      }
    } catch (e, stack) {
      AppLog.error('Defender exclusion change failed', error: e, stack: stack);
      if (mounted) _showSnack('$e', isError: true);
    } finally {
      if (mounted) setState(() => _defenderBusy = false);
    }
  }

  Future<_DefenderChoice?> _askDefender(
    List<String> paths,
    List<String> missing,
  ) {
    return showDialog<_DefenderChoice>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Change antivirus exclusions?'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: _buildDefenderExplanation(paths, missing),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(
              ClipboardData(text: _exclusionCommands(paths)),
            ),
            child: const Text('Copy commands'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(_DefenderChoice.remove),
            child: const Text('Remove exclusions'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(null),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: missing.isEmpty
                ? null
                : () => Navigator.of(dialogContext).pop(_DefenderChoice.add),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFDC2626),
            ),
            child: Text(
              missing.isEmpty
                  ? 'Nothing to add'
                  : 'Add ${missing.length} exclusion(s)',
            ),
          ),
        ],
      ),
    );
  }

  /// Why the exclusions are wanted, which folders they cover, and what the
  /// user gives up by adding them.
  Widget _buildDefenderExplanation(List<String> paths, List<String> missing) {
    final alreadySet = paths.length - missing.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _stepTitle('Why this is needed'),
        const SizedBox(height: 4),
        const Text(
          'The NTE mod loader is a DLL injector. Windows Defender '
          'removes that kind of file on sight, both from the game and '
          'from Modlinq\'s own folder. Without an exclusion your mods '
          'stop loading after the first game start, and every repair '
          'is undone within minutes.',
        ),
        const SizedBox(height: 14),
        _stepTitle('What stops being scanned'),
        const SizedBox(height: 4),
        for (final path in paths)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: SelectableText(
              '${missing.contains(path) ? '+ ' : '. '}$path',
              style: _monoSmall,
            ),
          ),
        if (alreadySet > 0) ...[
          const SizedBox(height: 4),
          Text(
            '$alreadySet of ${paths.length} already excluded.',
            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
          ),
        ],
        const SizedBox(height: 14),
        _stepTitle('Possible side effects'),
        const SizedBox(height: 4),
        const Text(
          '• Nothing inside those folders is scanned any more. Real '
          'malware placed there would not be caught.\n'
          '• The game folder holds executable code, and mods you '
          'install land in it. Downloaded mods are therefore never '
          'scanned either — only install mods from sources you trust.\n'
          '• The change is machine-wide, not just for Modlinq.\n'
          '• Changing this needs administrator rights, so Windows '
          'will ask for confirmation.\n'
          '• Reversible at any time with "Remove exclusions" here, or '
          'in Windows Security.',
        ),
        const SizedBox(height: 14),
        const Text(
          'Prefer to do it yourself? Copy the commands and run them '
          'in PowerShell as administrator.',
          style: TextStyle(fontSize: 12),
        ),
      ],
    );
  }

  /// Every folder the loader files pass through.
  static List<String> _exclusionPaths(ConfigService config) {
    final gamePath = (config.nteGamePath ?? '').trim();
    final installDir = UpdateService.installDir().path;
    if (installDir.isEmpty) throw StateError('no install folder');

    return DefenderExclusions.pathsFor(
      installDir: installDir,
      appDataDir: PathHelper.getAppDataPath(),
      nteGamePath: gamePath.isEmpty ? null : gamePath,
    );
  }

  static Widget _stepTitle(String text) {
    if (text.isEmpty) throw ArgumentError.value(text, 'text', 'must not be empty');
    if (text.length > 500) throw ArgumentError.value(text.length, 'text', 'too long');
    return Text(text, style: const TextStyle(fontWeight: FontWeight.bold));
  }

  static String _exclusionCommands(List<String> paths) {
    if (paths.isEmpty) throw ArgumentError.value(paths, 'paths', 'must not be empty');
    if (paths.length > 64) throw ArgumentError.value(paths.length, 'paths', 'too many');
    return paths.map((path) => 'Add-MpPreference -ExclusionPath "$path"').join('\n');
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

  /// Version row with a manual check, so nobody has to restart the app to
  /// find out whether a release is waiting.
  Widget _buildUpdateCheck(bool isDarkMode) {
    final result = ref.watch(updateCheckProvider);

    final (String status, Color color) = switch (result?.availability) {
      null => ('Not checked yet', Colors.grey.shade600),
      UpdateAvailability.upToDate => ('You are on the latest release', Colors.green.shade600),
      UpdateAvailability.available => (
        'Version ${result!.info!.version} is ready to install',
        const Color(0xFF38BDF8),
      ),
      UpdateAvailability.unsupported => (
        result!.error ?? 'This copy cannot update itself',
        Colors.orange.shade600,
      ),
      UpdateAvailability.failed => (
        'Check failed: ${result!.error}',
        Colors.red.shade400,
      ),
    };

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
      child: Row(
        children: [
          Expanded(child: _buildVersionStatus(status, color, isDarkMode)),
          const SizedBox(width: 12),
          if (result?.hasUpdate ?? false)
            ElevatedButton.icon(
              onPressed: () => UpdateDialog.show(context, result!),
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Install'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0EA5E9),
                foregroundColor: Colors.white,
              ),
            )
          else
            OutlinedButton(
              onPressed: _checkingUpdate ? null : _checkForUpdate,
              child: Text(_checkingUpdate ? 'Checking…' : 'Check for updates'),
            ),
        ],
      ),
    );
  }

  Widget _buildVersionStatus(String status, Color color, bool isDarkMode) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Installed version v$appVersion',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: isDarkMode ? Colors.grey[200] : Colors.grey[800],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _checkingUpdate ? 'Checking…' : status,
          style: TextStyle(fontSize: 12, color: color, height: 1.4),
        ),
      ],
    );
  }

  Future<void> _checkForUpdate() async {
    setState(() => _checkingUpdate = true);
    try {
      final result = await UpdateService().check(
        includePrereleases: _testChannel,
      );
      if (!mounted) return;
      ref.read(updateCheckProvider.notifier).setValue(result);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  /// Collapsible group, so only the settings for the game being worked on are
  /// on screen at once.
  Widget _buildCollapsibleSection({
    required String title,
    required bool isDarkMode,
    required List<Widget> children,
    String? subtitle,
    bool initiallyExpanded = false,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: isDarkMode
            ? Colors.white.withValues(alpha: 0.03)
            : Colors.black.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDarkMode
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Theme(
        // The default divider draws a hard line across the rounded corners.
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          leading: Icon(Icons.folder_outlined, size: 20, color: Colors.grey[600]),
          title: Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          subtitle: subtitle == null
              ? null
              : Text(
                  subtitle,
                  style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                ),
          children: children,
        ),
      ),
    );
  }

}

/// What the antivirus dialog was answered with.
enum _DefenderChoice { add, remove }

