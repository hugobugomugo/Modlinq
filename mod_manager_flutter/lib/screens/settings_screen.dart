import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import '../core/app_version.dart';
import '../core/constants.dart';
import '../services/api_service.dart';
import '../utils/path_helper.dart';
import '../utils/state_providers.dart';
import '../utils/game_roster.dart';
import '../games/deadlock/deadlock_detection.dart';
import '../games/game_registry.dart';
import '../games/deadlock/deadlock_manager.dart';
import '../services/app_log.dart';
import '../services/integrity_repair.dart';
import '../services/defender_exclusions.dart';
import '../services/diagnostics_report.dart';
import '../services/integrity_service.dart';
import '../services/uninstall_service.dart';
import '../services/uninstall_wiring.dart';
import '../services/platform_service_factory.dart';
import '../services/nte_bundled_mods.dart';
import '../services/nte_game_detection.dart';
import '../services/nte_loader_installer.dart';
import '../services/nte_loader_service.dart';
import '../services/nte_mod_manager.dart';
import '../services/update_service.dart';
import 'components/update_dialog.dart';
import '../l10n/app_localizations.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> with TickerProviderStateMixin {
  final _modsPathController = TextEditingController();
  final _saveModsPathController = TextEditingController();
  final _wwModsPathController = TextEditingController();
  final _wwSaveModsPathController = TextEditingController();
  final _nteGamePathController = TextEditingController();
  final _nteLibraryPathController = TextEditingController();
  final _deadlockGamePathController = TextEditingController();
  final _deadlockLibraryPathController = TextEditingController();
  bool isLoading = false;
  String _selectedLanguage = 'en';
  bool _isUpdatingLanguage = false;
  bool _persistModSettings = true;
  bool _testChannel = false;
  NteLoaderService? _nteLoader;
  NteLoaderStatus? _nteLoaderStatus;
  bool _nteAnticensor = false;
  bool _nteHideUid = false;
  bool _nteLoaderBusy = false;
  bool _repairBusy = false;
  bool _uninstallBusy = false;
  bool _defenderBusy = false;
  bool _exportBusy = false;
  bool _checkingUpdate = false;
  Map<String, List<String>> _hiddenModsByGame = const {};
  List<String> _hiddenGames = const [];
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
    _modsPathController.dispose();
    _saveModsPathController.dispose();
    _wwModsPathController.dispose();
    _wwSaveModsPathController.dispose();
    _nteGamePathController.dispose();
    _nteLibraryPathController.dispose();
    _deadlockGamePathController.dispose();
    _deadlockLibraryPathController.dispose();
    super.dispose();
  }

  Future<void> loadConfig() async {
    setState(() => isLoading = true);
    try {
      final config = await ApiService.getConfig();
      final configService = await ApiService.getConfigService();
      setState(() {
        _modsPathController.text = config['mods_path'] ?? '';
        _saveModsPathController.text = config['save_mods_path'] ?? '';
        _wwModsPathController.text = config['mods_path_ww'] ?? '';
        _wwSaveModsPathController.text = config['save_mods_path_ww'] ?? '';
        _nteGamePathController.text = configService.nteGamePath ?? '';
        _nteLibraryPathController.text = NteModManager.resolveLibraryPath(configService);
        _deadlockGamePathController.text = configService.deadlockGamePath ?? '';
        _deadlockLibraryPathController.text =
            DeadlockModManager.resolveLibraryPath(configService);
        _selectedLanguage = config['language'] ?? 'en';
        _persistModSettings = configService.persistModSettings;
        _testChannel = configService.testChannel;
        isLoading = false;
      });

      _nteLoader = NteLoaderService.fromConfig(configService);
      _refreshNteLoader();
      unawaited(_loadHiddenMods());
    } catch (e) {
      setState(() => isLoading = false);
    }
  }

  Future<void> pickModsPath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => _modsPathController.text = result);
    }
  }

  Future<void> pickSaveModsPath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => _saveModsPathController.text = result);
    }
  }

  Future<void> pickWwModsPath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => _wwModsPathController.text = result);
    }
  }

  Future<void> pickWwSaveModsPath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => _wwSaveModsPathController.text = result);
    }
  }

  Future<void> pickNteGamePath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result == null) return;

    if (!NteGameDetection.validate(result).valid) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.loc.t('nte.setup.invalid_folder')),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
      return;
    }

    setState(() => _nteGamePathController.text = result);
  }

  /// Finds Deadlock in a Steam library, so the user rarely has to browse.
  Future<void> pickDeadlockGamePath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result == null) return;

    if (!DeadlockDetection.validate(result).valid) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Not a Deadlock folder (game/citadel is missing)'),
          ),
        );
      }
      return;
    }

    setState(() => _deadlockGamePathController.text = result);
  }

  Future<void> pickDeadlockLibraryPath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => _deadlockLibraryPathController.text = result);
    }
  }

  Future<void> pickNteLibraryPath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => _nteLibraryPathController.text = result);
    }
  }

  Future<void> saveConfig() async {
    final loc = context.loc;
    try {
      final configService = await ApiService.getConfigService();
      await configService.setNteGamePath(_nteGamePathController.text);
      await configService.setNteLibraryPath(_nteLibraryPathController.text);
      await configService.setDeadlockGamePath(_deadlockGamePathController.text);
      await configService.setDeadlockLibraryPath(
        _deadlockLibraryPathController.text,
      );
      await ApiService.updateConfig(
        modsPath: _modsPathController.text,
        saveModsPath: _saveModsPathController.text,
        wwModsPath: _wwModsPathController.text,
        wwSaveModsPath: _wwSaveModsPathController.text,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(loc.t('settings.save_success')),
            behavior: SnackBarBehavior.floating,
            width: 200,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              loc.t('settings.errors.generic', params: {'message': '$e'}),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final isDarkMode = ref.watch(isDarkModeProvider);
    final selectedGame = ref.watch(selectedGameProvider);

    return Column(
      children: [
        // Header
        Container(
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
        ),
        // Content
        Expanded(
          child: isLoading
              ? Center(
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
                )
              : AnimationLimiter(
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
                            title: GameType.zzz.displayName,
                            subtitle: loc.t('settings.sections.paths'),
                            isDarkMode: isDarkMode,
                            initiallyExpanded: selectedGame == GameType.zzz,
                            children: [
                              _buildPathField(
                                label: loc.t('settings.paths.mods'),
                                hint: loc.t('settings.paths.mods_hint'),
                                controller: _modsPathController,
                                onBrowse: pickModsPath,
                                isDarkMode: isDarkMode,
                                loc: loc,
                              ),
                              const SizedBox(height: 16),
                              _buildPathField(
                                label: loc.t('settings.paths.save_mods'),
                                hint: loc.t('settings.paths.save_mods_hint'),
                                controller: _saveModsPathController,
                                onBrowse: pickSaveModsPath,
                                isDarkMode: isDarkMode,
                                loc: loc,
                              ),
                              const SizedBox(height: 24),
                              // F10 reload drives 3DMigoto through the ZZZ
                              // launcher, so it is offered for ZZZ only.
                              _buildSectionTitle(loc.t('settings.sections.auto_f10')),
                              const SizedBox(height: 16),
                              _buildF10Section(loc, isDarkMode),
                              const SizedBox(height: 24),
                              _buildSectionTitle('Hidden mods'),
                              const SizedBox(height: 16),
                              _buildHiddenMods(GameType.zzz, isDarkMode),
                            ],
                          ),
                          _buildCollapsibleSection(
                            title: GameType.wutheringWaves.displayName,
                            subtitle: loc.t('settings.sections.paths'),
                            isDarkMode: isDarkMode,
                            initiallyExpanded: selectedGame == GameType.wutheringWaves,
                            children: [
                              _buildPathField(
                                label: loc.t('settings.paths.mods'),
                                hint: loc.t('settings.paths.mods_hint'),
                                controller: _wwModsPathController,
                                onBrowse: pickWwModsPath,
                                isDarkMode: isDarkMode,
                                loc: loc,
                              ),
                              const SizedBox(height: 16),
                              _buildPathField(
                                label: loc.t('settings.paths.save_mods'),
                                hint: loc.t('settings.paths.save_mods_hint'),
                                controller: _wwSaveModsPathController,
                                onBrowse: pickWwSaveModsPath,
                                isDarkMode: isDarkMode,
                                loc: loc,
                              ),
                              const SizedBox(height: 24),
                              _buildSectionTitle('Hidden mods'),
                              const SizedBox(height: 16),
                              _buildHiddenMods(GameType.wutheringWaves, isDarkMode),
                            ],
                          ),
                          _buildCollapsibleSection(
                            title: GameType.nte.displayName,
                            subtitle: loc.t('settings.sections.paths'),
                            isDarkMode: isDarkMode,
                            initiallyExpanded: selectedGame == GameType.nte,
                            children: [
                              _buildPathField(
                                label: loc.t('settings.paths.nte_game'),
                                hint: loc.t('settings.paths.nte_game_hint'),
                                controller: _nteGamePathController,
                                onBrowse: pickNteGamePath,
                                isDarkMode: isDarkMode,
                                loc: loc,
                              ),
                              const SizedBox(height: 16),
                              _buildPathField(
                                label: loc.t('settings.paths.nte_library'),
                                hint: loc.t('settings.paths.nte_library_hint'),
                                controller: _nteLibraryPathController,
                                onBrowse: pickNteLibraryPath,
                                isDarkMode: isDarkMode,
                                loc: loc,
                              ),
                              const SizedBox(height: 24),
                              _buildNteLoaderSection(isDarkMode),
                              const SizedBox(height: 24),
                              _buildSectionTitle('Hidden mods'),
                              const SizedBox(height: 16),
                              _buildHiddenMods(GameType.nte, isDarkMode),
                            ],
                          ),
                          _buildCollapsibleSection(
                            title: GameType.deadlock.displayName,
                            subtitle: loc.t('settings.sections.paths'),
                            isDarkMode: isDarkMode,
                            initiallyExpanded: selectedGame == GameType.deadlock,
                            children: [
                              _buildPathField(
                                label: 'Deadlock folder',
                                hint: r'...\steamapps\common\Deadlock',
                                controller: _deadlockGamePathController,
                                onBrowse: pickDeadlockGamePath,
                                isDarkMode: isDarkMode,
                                loc: loc,
                              ),
                              const SizedBox(height: 16),
                              _buildPathField(
                                label: 'Mod library',
                                hint: '~/.local/share/modlinq/deadlock_mods',
                                controller: _deadlockLibraryPathController,
                                onBrowse: pickDeadlockLibraryPath,
                                isDarkMode: isDarkMode,
                                loc: loc,
                              ),
                              const SizedBox(height: 16),
                              _buildDeadlockTools(isDarkMode),
                              const SizedBox(height: 24),
                              _buildSectionTitle('Hidden mods'),
                              const SizedBox(height: 16),
                              _buildHiddenMods(GameType.deadlock, isDarkMode),
                            ],
                          ),
                          _buildCollapsibleSection(
                            title: loc.t('settings.sections.general'),
                            isDarkMode: isDarkMode,
                            children: [
                              _buildSectionTitle(loc.t('settings.sections.language')),
                              const SizedBox(height: 16),
                              _buildLanguageSelector(loc, isDarkMode),
                              const SizedBox(height: 24),
                              _buildSectionTitle(loc.t('settings.sections.auto_tag')),
                              const SizedBox(height: 16),
                              _buildAutoTagSection(loc, isDarkMode),
                              const SizedBox(height: 24),
                              _buildSectionTitle('Mod Settings Persistence'),
                              const SizedBox(height: 16),
                              _buildSettingRow(
                                label: 'Persist settings across skin swaps',
                                isDarkMode: isDarkMode,
                                trailing: Switch(
                                  value: _persistModSettings,
                                  onChanged: (value) async {
                                    setState(() => _persistModSettings = value);
                                    final configService = await ApiService.getConfigService();
                                    await configService.setPersistModSettings(value);
                                  },
                                ),
                              ),
                              const SizedBox(height: 8),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                child: Text(
                                  'When enabled (default), in-game settings changed via keybinds are saved by 3DMigoto and restored when you switch back to a mod. Disable to always reset to defaults on deactivation.',
                                  style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
                                ),
                              ),
                              const SizedBox(height: 24),
                              _buildSectionTitle('Updates'),
                              const SizedBox(height: 16),
                              _buildSettingRow(
                                label: 'Receive test builds',
                                isDarkMode: isDarkMode,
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
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                child: Text(
                                  'Off by default, which means only stable releases. Enable to also receive prerelease dev builds published from the test branch. Dev builds are less tested and a stable release always supersedes them.',
                                  style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
                                ),
                              ),
                              const SizedBox(height: 20),
                              _buildUpdateCheck(isDarkMode),
                              const SizedBox(height: 24),
                              _buildSectionTitle('Diagnostics'),
                              const SizedBox(height: 16),
                              _buildDiagnostics(isDarkMode),
                              const SizedBox(height: 24),
                              _buildSectionTitle('Hidden games'),
                              const SizedBox(height: 16),
                              _buildHiddenGames(isDarkMode),
                              const SizedBox(height: 24),
                              _buildSectionTitle('Uninstall'),
                              const SizedBox(height: 16),
                              _buildUninstall(isDarkMode),
                            ],
                          ),
                          const SizedBox(height: 16),
                          // Appearance Section
                          _buildSectionTitle(loc.t('settings.sections.appearance')),
                          const SizedBox(height: 16),
                          _buildSettingRow(
                            label: loc.t('settings.appearance.dark_mode'),
                            trailing: Switch(
                              value: isDarkMode,
                              onChanged: (value) {
                                ref.read(isDarkModeProvider.notifier).setValue(value);
                              },
                              activeThumbColor: const Color(0xFF0EA5E9),
                            ),
                            isDarkMode: isDarkMode,
                          ),
                          const SizedBox(height: 32),
                          // Save Button
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: saveConfig,
                              icon: const Icon(Icons.save_outlined, size: 18),
                              label: Text(loc.t('settings.actions.save_configuration')),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF0EA5E9),
                                padding: const EdgeInsets.symmetric(vertical: 16),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          // Info Card
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0EA5E9).withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFF0EA5E9).withValues(alpha: 0.1),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.info_outline,
                                  size: 20,
                                  color: const Color(0xFF0EA5E9),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    loc.t('settings.info.symlinks'),
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Colors.grey[600],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildLanguageSelector(AppLocalizations loc, bool isDarkMode) {
    final languageItems = {
      'en': loc.t('language_names.en'),
    };

    return _buildSettingRow(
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
      isDarkMode: isDarkMode,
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

  Widget _buildAutoTagSection(AppLocalizations loc, bool isDarkMode) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDarkMode ? Colors.grey[850] : Colors.grey[50],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDarkMode ? Colors.grey[700]! : Colors.grey[200]!,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF8B5CF6), Color(0xFFA855F7)],
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                loc.t('settings.auto_tag.title'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: isDarkMode ? Colors.white : Colors.black87,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            loc.t('settings.auto_tag.description'),
            style: TextStyle(
              fontSize: 14,
              color: Colors.grey[600],
              height: 1.5,
            ),
          ),
          const SizedBox(height: 16),
          _buildRequirement('✓', loc.t('settings.auto_tag.import_hint'), Colors.green),
          const SizedBox(height: 8),
          _buildRequirement(
            '✓',
            loc.t(
              'settings.auto_tag.characters_supported',
              params: {
                'count': '${GameRoster.of(ref.watch(selectedGameProvider)).characterIds.length}',
              },
            ),
            Colors.green,
          ),
          const SizedBox(height: 8),
          _buildRequirement('✓', loc.t('settings.auto_tag.naming_hint'), Colors.blue),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF8B5CF6).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: const Color(0xFF8B5CF6).withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.lightbulb_outline,
                  color: Color(0xFF8B5CF6),
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    loc.t('settings.auto_tag.example'),
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.grey[700],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _autoTagAllMods,
              icon: const Icon(Icons.auto_awesome, size: 18),
              label: Text(loc.t('settings.auto_tag.run_action')),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF8B5CF6),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            loc.t('settings.auto_tag.note'),
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey[500],
              fontStyle: FontStyle.italic,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Future<void> _autoTagAllMods() async {
    final loc = context.loc;
    setState(() => isLoading = true);

    try {
      bool dialogShown = false;
      if (mounted) {
        dialogShown = true;
        unawaited(showDialog(
          context: context,
          barrierDismissible: false,
          builder: (context) => PopScope(
            canPop: false,
            child: AlertDialog(
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 50,
                    height: 50,
                    child: CircularProgressIndicator(
                      strokeWidth: 4,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        Color(0xFF8B5CF6),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    loc.t('settings.auto_tag.dialog_title'),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    loc.t('settings.auto_tag.dialog_message'),
                    style: TextStyle(fontSize: 13, color: Colors.grey[600]),
                  ),
                ],
              ),
            ),
          ),
        ));
      }

      final autoTags = await ApiService.autoTagAllMods();

      if (mounted && dialogShown) {
        Navigator.of(context).pop();
      }

      if (autoTags.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(loc.t('settings.auto_tag.no_mods')),
              backgroundColor: Colors.orange,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } else {
        if (mounted) {
          final tagLabel = autoTags.length == 1
              ? loc.t('settings.auto_tag.tag_single')
              : loc.t('settings.auto_tag.tag_plural');
          final summaryText = loc.t(
            'settings.auto_tag.summary',
            params: {
              'count': '${autoTags.length}',
              'plural': tagLabel,
            },
          );

          unawaited(showDialog(
            context: context,
            builder: (context) => AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.auto_awesome, color: Color(0xFF8B5CF6), size: 28),
                  const SizedBox(width: 8),
                  Text(loc.t('settings.auto_tag.success_title')),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    summaryText,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF8B5CF6).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: const Color(0xFF8B5CF6).withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.label,
                              color: Color(0xFF8B5CF6),
                              size: 18,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              loc.t('settings.auto_tag.list_title'),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF8B5CF6),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ...autoTags.entries.take(5).map(
                              (entry) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 2,
                                ),
                                child: Text(
                                  '• ${entry.key} → ${GameRoster.of(ref.read(selectedGameProvider)).displayNameOf(entry.value)}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                        if (autoTags.length > 5)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              loc.t(
                                'mods.import.auto_tag_and_more',
                                params: {'count': '${autoTags.length - 5}'},
                              ),
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey[600],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    loc.t('settings.auto_tag.success_message'),
                    style: TextStyle(fontSize: 13, color: Colors.grey[600]),
                  ),
                ],
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF8B5CF6),
                  ),
                  child: Text(loc.t('settings.auto_tag.ok')),
                ),
              ],
            ),
          ));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              loc.t('settings.auto_tag.error', params: {'message': '$e'}),
            ),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => isLoading = false);
      }
    }
  }

  Widget _buildF10Section(AppLocalizations loc, bool isDarkMode) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDarkMode ? Colors.grey[850] : Colors.grey[50],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDarkMode ? Colors.grey[700]! : Colors.grey[200]!,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.keyboard,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                loc.t('settings.auto_f10.title'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: isDarkMode ? Colors.white : Colors.black87,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            loc.t('settings.auto_f10.description'),
            style: TextStyle(
              fontSize: 14,
              color: Colors.grey[600],
              height: 1.5,
            ),
          ),
          const SizedBox(height: 16),
          _buildRequirement(
            '✓',
            loc.t('settings.auto_f10.requirements.launcher'),
            Colors.green,
          ),
          const SizedBox(height: 8),
          _buildRequirement(
            '✓',
            loc.t('settings.auto_f10.requirements.config'),
            Colors.green,
          ),
          const SizedBox(height: 8),
          _buildRequirement(
            '⚡',
            loc.t('settings.auto_f10.requirements.tools'),
            Colors.orange,
          ),
          const SizedBox(height: 16),
          // Auto F10 Status
          _buildAutoF10Status(loc, isDarkMode),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _installF10Dependencies,
                  icon: const Icon(Icons.download, size: 16),
                  label: Text(loc.t('settings.auto_f10.install_dependencies')),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0EA5E9),
                    side: const BorderSide(color: Color(0xFF0EA5E9)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _showF10Instructions,
                  icon: const Icon(Icons.help_outline, size: 16),
                  label: Text(loc.t('settings.auto_f10.show_instructions')),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0EA5E9),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRequirement(String icon, String text, Color color) {
    return Row(
      children: [
        Container(
          width: 20,
          alignment: Alignment.center,
          child: Text(
            icon,
            style: TextStyle(
              color: color,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              color: Colors.grey[600],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAutoF10Status(AppLocalizations loc, bool isDarkMode) {
    final autoF10Enabled = ref.watch(autoF10ReloadProvider);
    
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: autoF10Enabled 
            ? const Color(0xFF10B981).withValues(alpha: 0.1)
            : const Color(0xFFEF4444).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: autoF10Enabled 
              ? const Color(0xFF10B981).withValues(alpha: 0.3)
              : const Color(0xFFEF4444).withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: autoF10Enabled 
                  ? const Color(0xFF10B981)
                  : const Color(0xFFEF4444),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: (autoF10Enabled ? const Color(0xFF10B981) : const Color(0xFFEF4444)).withValues(alpha: 0.4),
                  blurRadius: 8,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: Icon(
              autoF10Enabled ? Icons.power : Icons.power_off,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  loc.t('settings.auto_f10.status_title'),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: isDarkMode ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  autoF10Enabled 
                      ? loc.t('settings.auto_f10.enabled')
                      : loc.t('settings.auto_f10.disabled'),
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey[600],
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: autoF10Enabled,
            onChanged: (value) {
              ref.read(autoF10ReloadProvider.notifier).setValue(value);
            },
            activeThumbColor: const Color(0xFF10B981),
            inactiveThumbColor: const Color(0xFFEF4444),
          ),
        ],
      ),
    );
  }

  void _installF10Dependencies() async {
    final modManagerService = await ref.read(modManagerServiceProvider.future);
    await modManagerService.installF10Dependencies();
    
    if (mounted) {
      final loc = context.loc;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(loc.t('settings.dialogs.dependencies_message')),
          backgroundColor: const Color(0xFF0EA5E9),
        ),
      );
    }
  }

  void _showF10Instructions() {
    final loc = context.loc;
    unawaited(showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.t('settings.dialogs.instructions_title')),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  loc.t('settings.auto_f10.instructions.step1_title'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(loc.t('settings.auto_f10.instructions.step1_link')),
                const SizedBox(height: 16),
                Text(
                  loc.t('settings.auto_f10.instructions.step2_title'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey[100],
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    loc.t('settings.auto_f10.instructions.step2_code'),
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  loc.t('settings.auto_f10.instructions.step3_title'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(loc.t('settings.auto_f10.instructions.step3_platform')),
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(top: 4, bottom: 8),
                  decoration: BoxDecoration(
                    color: Colors.grey[100],
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    loc.t('settings.auto_f10.instructions.step3_code'),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  loc.t('settings.auto_f10.instructions.step4_title'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey[100],
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    loc.t('settings.auto_f10.instructions.step4_code'),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.orange[50],
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange[200]!),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber, color: Colors.orange[700]),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              loc.t('settings.auto_f10.instructions.warning_title'),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.orange[900],
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              loc.t('settings.auto_f10.instructions.warning_body'),
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.orange[900],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  loc.t('settings.auto_f10.instructions.workflow_title'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(loc.t('settings.auto_f10.instructions.workflow_step1'), style: const TextStyle(fontSize: 13)),
                Text(loc.t('settings.auto_f10.instructions.workflow_step2'), style: const TextStyle(fontSize: 13)),
                Text(loc.t('settings.auto_f10.instructions.workflow_step3'), style: const TextStyle(fontSize: 13)),
                Text(loc.t('settings.auto_f10.instructions.workflow_step4'), style: const TextStyle(fontSize: 13)),
                Text(loc.t('settings.auto_f10.instructions.workflow_step5'), style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue[50],
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue[200]!),
                  ),
                  child: Text(
                    loc.t('settings.auto_f10.instructions.details_file'),
                    style: TextStyle(color: Colors.blue[900], fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(loc.t('settings.dialogs.ok')),
          ),
        ],
      ),
    ));
  }

  Future<void> _loadHiddenMods() async {
    final configService = await ApiService.getConfigService();

    final byGame = {
      for (final module in GameRegistry.modules)
        module.key: configService.hiddenMods(module.key),
    };
    if (!mounted) return;

    setState(() {
      _hiddenModsByGame = byGame;
      _hiddenGames = configService.hiddenGames;
    });
  }

  /// Lists what the user hid in this game's grid, with a way back.
  ///
  /// It sits in the game's own section because a hidden mod belongs to one
  /// game; showing NTE's hidden mods while Deadlock is selected was the bug
  /// this replaces.
  Widget _buildHiddenMods(GameType game, bool isDarkMode) {
    final hidden = _hiddenModsByGame[game.key] ?? const [];

    if (hidden.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          'Nothing is hidden for ${game.displayName}. Right-click a mod card '
          'and pick Hide to take it out of the grid without deleting it.',
          style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in hidden)
              InputChip(
                label: Text(name, style: const TextStyle(fontSize: 12)),
                deleteIcon: const Icon(Icons.visibility_rounded, size: 16),
                onDeleted: () => _unhideMod(game, name),
                onPressed: () => _unhideMod(game, name),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Click to show it again. A mod you also uninstalled comes back '
            'disabled - the copy in your library was never touched.',
            style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
          ),
        ),
      ],
    );
  }

  Future<void> _unhideMod(GameType game, String modName) async {
    final configService = await ApiService.getConfigService();
    await configService.setModHidden(game.key, modName, false);

    await _loadHiddenMods();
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
          Wrap(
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
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.description_outlined, size: 16),
                label: const Text('Export full report'),
              ),
              OutlinedButton.icon(
                onPressed: _defenderBusy ? null : _manageDefenderExclusions,
                icon: _defenderBusy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.shield_outlined, size: 16),
                label: const Text('Antivirus exclusions'),
              ),
              OutlinedButton.icon(
                onPressed: _repairBusy ? null : _checkAndRepairInstall,
                icon: _repairBusy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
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
          ),
        ],
      ),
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
                    _formatBytes(task.bytes),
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
                    'Frees about ${_formatBytes(total)}.',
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

  static String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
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

  /// Turns a Flutter asset failure into something a user can act on.
  ///
  /// `Unable to load asset: ...` is what antivirus removal looks like from
  /// inside the app, and it tells the user nothing at all.
  static String _friendlyError(Object error) {
    final text = '$error';
    if (!text.contains('Unable to load asset')) return text;

    return 'A file Modlinq ships is missing, which almost always means '
        'antivirus removed it. Use "Check & repair installation" under '
        'Diagnostics.';
  }

  /// Verifies the files this app shipped and offers to put back what is gone.
  Future<void> _checkAndRepairInstall() async {
    setState(() => _repairBusy = true);
    try {
      final service = IntegrityService(
        installDir: UpdateService.installDir(),
      );
      final report = await service.check();

      AppLog.info(
        'Integrity check: ${report.healthy ? 'ok' : '${report.broken.length} damaged'}',
        details: report.files
            .map((f) => '${f.state.name.padRight(7)} ${f.assetKey}')
            .join('\n'),
      );

      if (!mounted) return;
      if (report.healthy) {
        _showSnack('Installation intact, ${report.files.length} files verified');
        return;
      }

      final confirmed = await _confirmRepair(report);
      if (confirmed != true || !mounted) return;

      final result = await IntegrityRepair.forInstalledApp().run(report);
      final after = await service.check();

      if (!mounted) return;
      _showSnack(
        after.healthy
            ? 'Restored ${result.restored.length} file(s). '
                  'Add the antivirus exclusion, or they will be removed again.'
            : 'Repair ran but ${after.broken.length} file(s) are still '
                  'damaged — antivirus is most likely deleting them again.',
        isError: !after.healthy,
      );
    } catch (e, stack) {
      AppLog.error('Integrity check or repair failed', error: e, stack: stack);
      if (mounted) _showSnack('$e', isError: true);
    } finally {
      if (mounted) setState(() => _repairBusy = false);
    }
  }

  /// Names the likely cause and the exclusion, because repairing without one
  /// only buys minutes before the same files are removed again.
  Future<bool?> _confirmRepair(IntegrityReport report) {
    final mb = (report.brokenBytes / (1024 * 1024)).toStringAsFixed(1);

    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Damaged installation'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${report.broken.length} of ${report.files.length} files '
                  'Modlinq ships are missing or altered. The mod loader is a '
                  'DLL injector, so antivirus removes it on sight.',
                ),
                const SizedBox(height: 12),
                for (final file in report.broken)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: SelectableText(
                      '${file.state.name}: ${file.assetKey}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                const Text(
                  'Repair downloads the full release package this build came '
                  'from and puts only these files back, after checking every '
                  'byte against this build. Without an exclusion they will be '
                  'deleted again within minutes.',
                ),
                const SizedBox(height: 12),
                const Text(
                  'Run in PowerShell as administrator first:',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  _exclusionCommands(),
                  style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(
              ClipboardData(text: _exclusionCommands()),
            ),
            child: const Text('Copy commands'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('Repair ($mb MB of files)'),
          ),
        ],
      ),
    );
  }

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

      final paths = _exclusionPaths();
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
    final alreadySet = paths.length - missing.length;

    TextStyle mono() => const TextStyle(fontSize: 11, fontFamily: 'monospace');

    return showDialog<_DefenderChoice>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Change antivirus exclusions?'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Why this is needed',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                const Text(
                  'The NTE mod loader is a DLL injector. Windows Defender '
                  'removes that kind of file on sight, both from the game and '
                  'from Modlinq\'s own folder. Without an exclusion your mods '
                  'stop loading after the first game start, and every repair '
                  'is undone within minutes.',
                ),
                const SizedBox(height: 14),
                const Text(
                  'What stops being scanned',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                for (final path in paths)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: SelectableText(
                      '${missing.contains(path) ? '+ ' : '. '}$path',
                      style: mono(),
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
                const Text(
                  'Possible side effects',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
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
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(
              ClipboardData(text: _exclusionCommands()),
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

  /// Every folder the loader files pass through.
  List<String> _exclusionPaths() {
    final gamePath = _nteGamePathController.text.trim();

    return DefenderExclusions.pathsFor(
      installDir: UpdateService.installDir().path,
      appDataDir: PathHelper.getAppDataPath(),
      nteGamePath: gamePath.isEmpty ? null : gamePath,
    );
  }

  String _exclusionCommands() => _exclusionPaths()
      .map((path) => 'Add-MpPreference -ExclusionPath "$path"')
      .join('\n');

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

  /// Games the user took out of the rail. Without this list they would be
  /// gone for good, because the rail is exactly where they are missing.
  Widget _buildHiddenGames(bool isDarkMode) {
    if (_hiddenGames.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          'Every game is shown in the rail. Right-click a game tile and pick '
          '"Hide game" to take it out; nothing about its mods changes.',
          style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final key in _hiddenGames)
          InputChip(
            label: Text(
              GameRegistry.byKey(key)?.displayName ?? key,
              style: const TextStyle(fontSize: 12),
            ),
            deleteIcon: const Icon(Icons.visibility_rounded, size: 16),
            onDeleted: () => _unhideGame(key),
            onPressed: () => _unhideGame(key),
          ),
      ],
    );
  }

  Future<void> _unhideGame(String gameKey) async {
    final configService = await ApiService.getConfigService();
    await configService.setHiddenGames(
      configService.hiddenGames.where((key) => key != gameKey).toList(),
    );

    await _loadHiddenMods();
  }

  /// Auto-detect plus the gameinfo repair, which is the fix for "all my mods
  /// vanished after a game update".
  Widget _buildDeadlockTools(bool isDarkMode) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                final install = DeadlockDetection.autoDetect();
                if (!mounted) return;

                if (!install.valid) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Deadlock not found in any Steam library'),
                    ),
                  );
                  return;
                }

                setState(() => _deadlockGamePathController.text = install.path);
              },
              icon: const Icon(Icons.search, size: 16),
              label: const Text('Detect automatically'),
            ),
            OutlinedButton.icon(
              onPressed: _repairDeadlockGameinfo,
              icon: const Icon(Icons.healing_rounded, size: 16),
              label: const Text('Repair gameinfo.gi'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Deadlock updates overwrite gameinfo.gi and drop the addons search '
            'path, which stops every mod from loading. This puts the line back; '
            'enabling a mod does it automatically anyway.',
            style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
          ),
        ),
      ],
    );
  }

  Future<void> _repairDeadlockGameinfo() async {
    final configService = await ApiService.getConfigService();
    final manager = DeadlockModManager.fromConfig(configService);
    if (!mounted) return;

    if (manager == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Set the Deadlock folder first')),
      );
      return;
    }

    try {
      final repaired = await manager.repairGameinfo();
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            repaired
                ? 'addons search path restored'
                : 'gameinfo.gi was already fine',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$e')));
    }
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
          Expanded(
            child: Column(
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
            ),
          ),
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

  /// Reads what is actually in the game folder rather than what config says.
  /// A folder cleaned by hand then shows as off instead of lying to the user.
  void _refreshNteLoader() {
    final loader = _nteLoader;
    if (!mounted) return;

    setState(() {
      _nteLoaderStatus = loader?.status;
      _nteAnticensor =
          loader?.isBundledModInstalled(NteBundledMod.anticensor) ?? false;
      _nteHideUid = loader?.isBundledModInstalled(NteBundledMod.hideUid) ?? false;
    });
  }

  Future<void> _runNteLoaderAction(
    Future<void> Function(NteLoaderService loader) action,
  ) async {
    final loader = _nteLoader;
    if (loader == null || _nteLoaderBusy) return;

    setState(() => _nteLoaderBusy = true);
    try {
      await action(loader);
    } catch (e, stack) {
      // Only ever shown in a snackbar before, so a user report arrived with
      // an error nobody could look up afterwards.
      AppLog.error('Loader action failed', error: e, stack: stack);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => _nteLoaderBusy = false);
      _refreshNteLoader();
    }
  }

  /// File names of `.asi` mods in the library. They live next to the loader,
  /// so wiping `~mods` alone would leave them running.
  Future<List<String>> _nteInstalledAsiNames() async {
    final configService = await ApiService.getConfigService();
    final manager = NteModManager.fromConfig(configService);
    if (manager == null) return const [];

    return manager
        .listMods()
        .where((mod) => mod.isAsi)
        .expand((mod) => mod.files.map(p.basename))
        .toList();
  }

  Future<void> _confirmNteClean() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clean game folder'),
        content: const Text(
          'Removes every installed mod, the loader, Anticensor and Hide UID '
          'from the game folder. Your mod library is not touched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Clean'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final asiNames = await _nteInstalledAsiNames();
    await _runNteLoaderAction(
      (loader) => loader.clean(installedAsiNames: asiNames),
    );
  }

  Widget _buildNteLoaderSection(bool isDarkMode) {
    final loader = _nteLoader;
    final status = _nteLoaderStatus;

    if (loader == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          'Set a valid game folder to manage the mod loader.',
          style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
        ),
      );
    }

    final installed = status?.valid ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle('Mod loader'),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            installed
                ? 'Installed for ${loader.edition.key.toUpperCase()} (${status!.proxyNames.join(', ')})'
                : 'Missing: ${status?.missingFiles.join(', ') ?? 'unknown'}. '
                      'Installs automatically when you enable a mod.',
            style: TextStyle(
              fontSize: 12,
              color: installed ? Colors.green[600] : Colors.grey[600],
              height: 1.4,
            ),
          ),
        ),
        const SizedBox(height: 16),
        _buildSettingRow(
          label: 'Anticensor',
          isDarkMode: isDarkMode,
          trailing: Switch(
            value: _nteAnticensor,
            onChanged: _nteLoaderBusy
                ? null
                : (value) => _runNteLoaderAction(
                    (loader) async {
                      final configService = await ApiService.getConfigService();
                      await configService.setNteAnticensor(value);
                      await loader.setBundledMod(
                        NteBundledMod.anticensor,
                        value,
                      );
                    },
                  ),
          ),
        ),
        const SizedBox(height: 8),
        _buildSettingRow(
          label: 'Hide UID',
          isDarkMode: isDarkMode,
          trailing: Switch(
            value: _nteHideUid,
            onChanged: _nteLoaderBusy
                ? null
                : (value) => _runNteLoaderAction(
                    (loader) async {
                      final configService = await ApiService.getConfigService();
                      await configService.setNteHideUid(value);
                      await loader.setBundledMod(NteBundledMod.hideUid, value);
                    },
                  ),
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: _nteLoaderBusy
                  ? null
                  : () => _runNteLoaderAction((loader) => loader.install()),
              child: Text(installed ? 'Reinstall loader' : 'Install loader'),
            ),
            OutlinedButton(
              onPressed: _nteLoaderBusy
                  ? null
                  : () => _runNteLoaderAction((loader) => loader.uninstall()),
              child: const Text('Remove loader'),
            ),
            OutlinedButton(
              onPressed: _nteLoaderBusy ? null : _confirmNteClean,
              child: const Text('Clean game folder'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
      ),
    );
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

  Widget _buildPathField({
    required String label,
    required String hint,
    required TextEditingController controller,
    required VoidCallback onBrowse,
    required bool isDarkMode,
    required AppLocalizations loc,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: Colors.grey[600],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                decoration: InputDecoration(
                  hintText: hint,
                  hintStyle: TextStyle(fontSize: 13, color: Colors.grey[500]),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                      color: isDarkMode ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.1),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                      color: isDarkMode ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.1),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFF0EA5E9)),
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 13),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: onBrowse,
              icon: const Icon(Icons.folder_outlined, size: 18),
              label: Text(loc.t('settings.paths.browse')),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSettingRow({
    required String label,
    required Widget trailing,
    required bool isDarkMode,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDarkMode ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
          trailing,
        ],
      ),
    );
  }
}

/// What the antivirus dialog was answered with.
enum _DefenderChoice { add, remove }
