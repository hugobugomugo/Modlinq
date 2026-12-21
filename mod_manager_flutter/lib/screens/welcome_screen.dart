import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import '../games/game_registry.dart';
import '../packs/packs_provider.dart';
import '../packs/selected_games_file.dart';
import '../services/api_service.dart';
import '../services/app_log.dart';
import '../services/update_service.dart';
import '../games/deadlock/deadlock_detection.dart';
import '../games/silver_palace/silver_palace_detection.dart';
import '../services/nte_game_detection.dart';
import '../utils/state_providers.dart';
import '../l10n/app_localizations.dart';

class WelcomeScreen extends ConsumerStatefulWidget {
  final VoidCallback onComplete;

  const WelcomeScreen({super.key, required this.onComplete});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> with TickerProviderStateMixin {
  int _currentStep = 0;
  final int _totalSteps = 4;

  /// Games ticked on the Games step, by key.
  final Set<String> _picked = {};
  
  String _selectedLanguage = 'en';
  final _modsPathController = TextEditingController();
  final _saveModsPathController = TextEditingController();
  final _wwModsPathController = TextEditingController();
  final _wwSaveModsPathController = TextEditingController();
  final _efModsPathController = TextEditingController();
  final _efSaveModsPathController = TextEditingController();
  final _nteGamePathController = TextEditingController();
  final _deadlockGamePathController = TextEditingController();
  final _spGamePathController = TextEditingController();
  final _nteLibraryPathController = TextEditingController();

  late AnimationController _fadeController;
  late Animation<double> _fadeAnimation;
  late AnimationController _slideController;
  late Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _fadeController, curve: Curves.easeIn),
    );
    
    _slideController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _slideController, curve: Curves.easeOutCubic));
    
    _picked.addAll(_installerChoice());

    unawaited(_fadeController.forward());
    unawaited(_slideController.forward());

    _selectedLanguage = ref.read(localeProvider).languageCode;
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _slideController.dispose();
    _modsPathController.dispose();
    _saveModsPathController.dispose();
    _wwModsPathController.dispose();
    _wwSaveModsPathController.dispose();
    _efModsPathController.dispose();
    _efSaveModsPathController.dispose();
    _nteGamePathController.dispose();
    _deadlockGamePathController.dispose();
    _spGamePathController.dispose();
    _nteLibraryPathController.dispose();
    super.dispose();
  }

  /// Games ticked in the Windows installer, if it left a choice behind.
  static List<String> _installerChoice() {
    try {
      return SelectedGamesFile.read(UpdateService.installDir().path) ?? const [];
    } catch (e) {
      AppLog.warn('Could not read the installer game choice', details: '$e');
      return const [];
    }
  }

  /// Picked games in registry order, so tabs and config follow the rail.
  List<GameType> get _pickedGames => [
    for (final module in GameRegistry.modules)
      if (_picked.contains(module.key)) module.type,
  ];

  void _nextStep() {
    if (_currentStep < _totalSteps - 1) {
      setState(() {
        _currentStep++;
        _fadeController.reset();
        _slideController.reset();
      });
      unawaited(_fadeController.forward());
      unawaited(_slideController.forward());
    } else {
      unawaited(_completeSetup());
    }
  }

  void _previousStep() {
    if (_currentStep > 0) {
      setState(() {
        _currentStep--;
        _fadeController.reset();
        _slideController.reset();
      });
      unawaited(_fadeController.forward());
      unawaited(_slideController.forward());
    }
  }

  /// saves whatever the user filled in; every game is optional and anything
  /// left blank stays unset so it can be configured later in settings
  Future<void> _completeSetup() async {
    try {
      await ApiService.setLanguage(_selectedLanguage);

      final config = await ApiService.getConfigService();
      final games = [for (final game in _pickedGames) game.key];
      if (!await config.setInstalledGames(games)) {
        throw StateError('could not save the picked games');
      }
      final packs = ref.read(packsProvider.notifier);
      for (final key in games) {
        unawaited(packs.install(key));
      }

      if (_modsPathController.text.isNotEmpty &&
          _saveModsPathController.text.isNotEmpty) {
        await config.setZzzPaths(
          _modsPathController.text,
          _saveModsPathController.text,
        );
      }

      if (_wwModsPathController.text.isNotEmpty &&
          _wwSaveModsPathController.text.isNotEmpty) {
        await config.setWwPaths(
          _wwModsPathController.text,
          _wwSaveModsPathController.text,
        );
      }

      if (_efModsPathController.text.isNotEmpty &&
          _efSaveModsPathController.text.isNotEmpty) {
        final saved = await config.setXxmiPaths(
          GameType.endfield.key,
          _efModsPathController.text,
          _efSaveModsPathController.text,
        );
        if (!saved) throw StateError('could not save the Endfield folders');
      }

      if (_nteGamePathController.text.isNotEmpty) {
        await config.setNteGamePath(_nteGamePathController.text);
      }
      if (_nteLibraryPathController.text.isNotEmpty) {
        await config.setNteLibraryPath(_nteLibraryPathController.text);
      }
      if (_deadlockGamePathController.text.isNotEmpty) {
        await config.setDeadlockGamePath(_deadlockGamePathController.text);
      }
      if (_spGamePathController.text.isNotEmpty) {
        final saved = await config.setGamePathOf(
          GameType.silverPalace.key,
          _spGamePathController.text,
        );
        if (!saved) throw StateError('could not save the Silver Palace folder');
      }

      widget.onComplete();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _pickModsPath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => _modsPathController.text = result);
    }
  }

  Future<void> _pickSaveModsPath() async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => _saveModsPathController.text = result);
    }
  }

  Future<void> _pickInto(TextEditingController controller) async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => controller.text = result);
    }
  }

  Future<void> _detectNteInstall() async {
    final loc = context.loc;
    final install = NteGameDetection.autoDetect();
    if (!mounted) return;

    if (install.valid) {
      setState(() => _nteGamePathController.text = install.path);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            loc.t('welcome.directories.detect_found', params: {'path': install.path}),
          ),
          backgroundColor: Colors.green,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(loc.t('welcome.directories.detect_none')),
          backgroundColor: Colors.orange,
        ),
      );
    }
  }

  bool _isConfigured(GameType game) => switch (game) {
    GameType.zzz => _modsPathController.text.isNotEmpty &&
        _saveModsPathController.text.isNotEmpty,
    GameType.wutheringWaves => _wwModsPathController.text.isNotEmpty &&
        _wwSaveModsPathController.text.isNotEmpty,
    GameType.nte => _nteGamePathController.text.isNotEmpty,
    GameType.deadlock => _deadlockGamePathController.text.isNotEmpty,
    GameType.silverPalace => _spGamePathController.text.isNotEmpty,
    GameType.endfield => _efModsPathController.text.isNotEmpty &&
        _efSaveModsPathController.text.isNotEmpty,
  };

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final isDarkMode = ref.watch(isDarkModeProvider);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDarkMode
                ? [
                    const Color(0xFF0F0F0F),
                    const Color(0xFF1A1A1A),
                  ]
                : [
                    const Color(0xFFF5F5F5),
                    Colors.white,
                  ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _buildHeader(loc, isDarkMode),
              Expanded(
                child: FadeTransition(
                  opacity: _fadeAnimation,
                  child: SlideTransition(
                    position: _slideAnimation,
                    child: _buildCurrentStep(loc, isDarkMode),
                  ),
                ),
              ),
              _buildFooter(loc, isDarkMode),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(AppLocalizations loc, bool isDarkMode) {
    return Container(
      padding: const EdgeInsets.all(32),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
              ),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0EA5E9).withValues(alpha: 0.4),
                  blurRadius: 30,
                  spreadRadius: 5,
                ),
              ],
            ),
            child: const Icon(Icons.games, color: Colors.white, size: 48),
          ),
          const SizedBox(height: 24),
          Text(
            loc.t('welcome.title'),
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.bold,
              color: isDarkMode ? Colors.white : Colors.black87,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            loc.t('welcome.subtitle'),
            style: TextStyle(
              fontSize: 16,
              color: Colors.grey[600],
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 32),
          _buildProgressIndicator(),
        ],
      ),
    );
  }

  Widget _buildProgressIndicator() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(_totalSteps, (index) {
        final isActive = index == _currentStep;
        final isCompleted = index < _currentStep;
        
        return Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: isActive ? 40 : 12,
              height: 12,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                gradient: isActive || isCompleted
                    ? const LinearGradient(
                        colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                      )
                    : null,
                color: isActive || isCompleted ? null : Colors.grey[300],
              ),
            ),
            if (index < _totalSteps - 1) const SizedBox(width: 8),
          ],
        );
      }),
    );
  }

  Widget _buildCurrentStep(AppLocalizations loc, bool isDarkMode) {
    switch (_currentStep) {
      case 0:
        return _buildLanguageStep(loc, isDarkMode);
      case 1:
        return _buildGamesStep(loc, isDarkMode);
      case 2:
        return _buildDirectoriesStep(loc, isDarkMode);
      case 3:
        return _buildCompleteStep(loc, isDarkMode);
      default:
        return const SizedBox();
    }
  }

  Widget _buildLanguageStep(AppLocalizations loc, bool isDarkMode) {
    final languageOptions = {
      'en': loc.t('language_names.en'),
    };

    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 600),
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ..._stepHeader(
              Icons.language,
              loc.t('welcome.language.title'),
              loc.t('welcome.language.description'),
              isDarkMode,
            ),
            const SizedBox(height: 48),
            AnimationLimiter(
              child: Column(
                children: AnimationConfiguration.toStaggeredList(
                  duration: const Duration(milliseconds: 375),
                  childAnimationBuilder: (widget) => SlideAnimation(
                    verticalOffset: 50.0,
                    child: FadeInAnimation(child: widget),
                  ),
                  children: [
                    for (final entry in languageOptions.entries)
                      _buildLanguageOption(entry.key, entry.value, isDarkMode),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Icon tile, title and one line of explanation at the top of a step.
  List<Widget> _stepHeader(
    IconData icon,
    String title,
    String description,
    bool isDarkMode,
  ) {
    return [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF0EA5E9).withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Icon(icon, size: 64, color: const Color(0xFF0EA5E9)),
      ),
      const SizedBox(height: 32),
      Text(
        title,
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.bold,
          color: isDarkMode ? Colors.white : Colors.black87,
        ),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 16),
      Text(
        description,
        style: TextStyle(fontSize: 16, color: Colors.grey[600]),
        textAlign: TextAlign.center,
      ),
    ];
  }

  Widget _buildLanguageOption(String code, String name, bool isDarkMode) {
    final isSelected = _selectedLanguage == code;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: InkWell(
        onTap: () {
          setState(() => _selectedLanguage = code);
          ref.read(localeProvider.notifier).setValue(Locale(code));
        },
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          padding: const EdgeInsets.all(20),
          decoration: _languageOptionDecoration(isSelected, isDarkMode),
          child: Row(
            children: [
              Icon(
                isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: isSelected ? Colors.white : Colors.grey[600],
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  name,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: isSelected
                        ? Colors.white
                        : (isDarkMode ? Colors.white : Colors.black87),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  BoxDecoration _languageOptionDecoration(bool isSelected, bool isDarkMode) {
    return BoxDecoration(
      gradient: isSelected
          ? const LinearGradient(
              colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
            )
          : null,
      color: isSelected
          ? null
          : (isDarkMode ? const Color(0xFF1A1A1A) : Colors.white),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(
        color: isSelected
            ? Colors.transparent
            : (isDarkMode
                ? Colors.white.withValues(alpha: 0.1)
                : Colors.black.withValues(alpha: 0.1)),
        width: 2,
      ),
      boxShadow: isSelected
          ? [
              BoxShadow(
                color: const Color(0xFF0EA5E9).withValues(alpha: 0.4),
                blurRadius: 20,
                spreadRadius: 2,
              ),
            ]
          : null,
    );
  }

  Widget _buildGamesStep(AppLocalizations loc, bool isDarkMode) {
    if (GameRegistry.modules.isEmpty) throw StateError('no games registered');
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 600),
        padding: const EdgeInsets.all(32),
        child: SingleChildScrollView(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ..._stepHeader(
                Icons.sports_esports,
                loc.t('welcome.games.title'),
                loc.t('welcome.games.description'),
                isDarkMode,
              ),
              const SizedBox(height: 24),
              for (final module in GameRegistry.modules)
                CheckboxListTile(
                  value: _picked.contains(module.key),
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(module.displayName),
                  onChanged: (ticked) => setState(() {
                    ticked ?? false ? _picked.add(module.key) : _picked.remove(module.key);
                  }),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDirectoriesStep(AppLocalizations loc, bool isDarkMode) {
    final games = _pickedGames;
    if (games.isEmpty) return const SizedBox();
    // Keyed by the picks, so going back and changing them builds a fresh
    // tab controller of the right length.
    return DefaultTabController(
      key: ValueKey(games.join(',')),
      length: games.length,
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 700),
          padding: const EdgeInsets.all(32),
          child: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ..._stepHeader(
                  Icons.folder_special,
                  loc.t('welcome.directories.title'),
                  loc.t('welcome.directories.description'),
                  isDarkMode,
                ),
                const SizedBox(height: 16),
                Text(
                  loc.t('welcome.directories.tabs_hint'),
                  style: TextStyle(fontSize: 13, color: Colors.grey[600]),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                _buildGameTabBar(games),
                const SizedBox(height: 24),
                SizedBox(
                  height: 260,
                  child: TabBarView(
                    children: [
                      for (final game in games)
                        SingleChildScrollView(
                          child: _buildGameTab(game, loc, isDarkMode),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// One tab per game, ticked once its folders are filled in.
  Widget _buildGameTabBar(List<GameType> games) {
    if (games.isEmpty) throw ArgumentError('no games to show');
    return TabBar(
      labelColor: const Color(0xFF0EA5E9),
      unselectedLabelColor: Colors.grey[600],
      indicatorColor: const Color(0xFF0EA5E9),
      tabs: [
        for (final game in games)
          Tab(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  _isConfigured(game)
                      ? Icons.check_circle
                      : Icons.circle_outlined,
                  size: 14,
                  color: _isConfigured(game)
                      ? Colors.green
                      : Colors.grey[500],
                ),
                const SizedBox(width: 6),
                Text(game.shortLabel),
              ],
            ),
          ),
      ],
    );
  }

  /// Looks for Deadlock in the Steam libraries, same as the NTE detect button.
  Future<void> _detectDeadlockInstall() async {
    final loc = context.loc;
    final install = DeadlockDetection.autoDetect();
    if (!mounted) return;

    if (install.valid) {
      setState(() => _deadlockGamePathController.text = install.path);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(install.path)),
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(loc.t('welcome.directories.detect_none'))),
    );
  }

  Widget _buildGameTab(GameType game, AppLocalizations loc, bool isDarkMode) {
    return switch (game) {
      GameType.deadlock => _buildDeadlockTab(loc, isDarkMode),
      GameType.silverPalace => _buildSilverPalaceTab(loc, isDarkMode),
      GameType.nte => _buildNteTab(loc, isDarkMode),
      GameType.zzz ||
      GameType.wutheringWaves ||
      GameType.endfield => _buildMigotoTab(game, loc, isDarkMode),
    };
  }

  Widget _detectButton(AppLocalizations loc, VoidCallback onPressed) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.search, size: 18),
        label: Text(loc.t('welcome.directories.detect')),
      ),
    );
  }

  Widget _buildDeadlockTab(AppLocalizations loc, bool isDarkMode) {
    return Column(
      children: [
        _buildPathField(
          label: 'Deadlock folder',
          hint: r'...\steamapps\common\Deadlock',
          controller: _deadlockGamePathController,
          onBrowse: () => _pickInto(_deadlockGamePathController),
          isDarkMode: isDarkMode,
          loc: loc,
        ),
        const SizedBox(height: 12),
        _detectButton(loc, _detectDeadlockInstall),
      ],
    );
  }

  /// Probes the launcher's fixed install folder, inside every Wine / Proton
  /// prefix on Linux.
  Future<void> _detectSilverPalaceInstall() async {
    final loc = context.loc;
    final install = SilverPalaceDetection.autoDetect();
    if (!mounted) return;

    final message = install.valid
        ? install.path
        : loc.t('welcome.directories.detect_none');
    if (install.valid) {
      setState(() => _spGamePathController.text = install.path);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Widget _buildSilverPalaceTab(AppLocalizations loc, bool isDarkMode) {
    return Column(
      children: [
        _buildPathField(
          label: 'Silver Palace folder',
          hint: r'...\SilverPalaceLauncherGlobal\Silver Palace',
          controller: _spGamePathController,
          onBrowse: () => _pickInto(_spGamePathController),
          isDarkMode: isDarkMode,
          loc: loc,
        ),
        const SizedBox(height: 12),
        _detectButton(loc, _detectSilverPalaceInstall),
      ],
    );
  }

  Widget _buildNteTab(AppLocalizations loc, bool isDarkMode) {
    return Column(
      children: [
        _buildPathField(
          label: loc.t('welcome.directories.nte_game_label'),
          hint: loc.t('welcome.directories.nte_game_hint'),
          controller: _nteGamePathController,
          onBrowse: () => _pickInto(_nteGamePathController),
          isDarkMode: isDarkMode,
          loc: loc,
        ),
        const SizedBox(height: 12),
        _detectButton(loc, _detectNteInstall),
        const SizedBox(height: 12),
        _buildPathField(
          label: loc.t('welcome.directories.nte_library_label'),
          hint: loc.t('welcome.directories.nte_library_hint'),
          controller: _nteLibraryPathController,
          onBrowse: () => _pickInto(_nteLibraryPathController),
          isDarkMode: isDarkMode,
          loc: loc,
        ),
      ],
    );
  }

  /// ZZZ, Wuthering Waves and Endfield: an XXMI mods folder and a library
  /// folder.
  Widget _buildMigotoTab(GameType game, AppLocalizations loc, bool isDarkMode) {
    final isZzz = game == GameType.zzz;
    final (mods, save) = switch (game) {
      GameType.zzz => (_modsPathController, _saveModsPathController),
      GameType.wutheringWaves => (_wwModsPathController, _wwSaveModsPathController),
      GameType.endfield => (_efModsPathController, _efSaveModsPathController),
      _ => throw ArgumentError.value(game, 'game', 'not an XXMI game'),
    };
    return Column(
      children: [
        _buildPathField(
          label: '${game.displayName} — ${loc.t('welcome.directories.mods_label')}',
          hint: loc.t('welcome.directories.mods_hint'),
          controller: mods,
          onBrowse: isZzz ? _pickModsPath : () => _pickInto(mods),
          isDarkMode: isDarkMode,
          loc: loc,
        ),
        const SizedBox(height: 24),
        _buildPathField(
          label: '${game.displayName} — ${loc.t('welcome.directories.save_mods_label')}',
          hint: loc.t('welcome.directories.save_mods_hint'),
          controller: save,
          onBrowse: isZzz ? _pickSaveModsPath : () => _pickInto(save),
          isDarkMode: isDarkMode,
          loc: loc,
        ),
      ],
    );
  }

  Widget _buildCompleteStep(AppLocalizations loc, bool isDarkMode) {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 600),
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF10B981), Color(0xFF34D399)],
                ),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF10B981).withValues(alpha: 0.4),
                    blurRadius: 30,
                    spreadRadius: 5,
                  ),
                ],
              ),
              child: const Icon(Icons.check_circle, color: Colors.white, size: 72),
            ),
            const SizedBox(height: 32),
            Text(
              loc.t('welcome.complete.title'),
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.bold,
                color: isDarkMode ? Colors.white : Colors.black87,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Text(
              loc.t('welcome.complete.description'),
              style: TextStyle(
                fontSize: 18,
                color: Colors.grey[600],
              ),
              textAlign: TextAlign.center,
            ),
          ],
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
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDarkMode ? const Color(0xFF1A1A1A) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDarkMode
              ? Colors.white.withValues(alpha: 0.1)
              : Colors.black.withValues(alpha: 0.1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: isDarkMode ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: TextStyle(fontSize: 14, color: Colors.grey[500]),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: isDarkMode
                            ? Colors.white.withValues(alpha: 0.1)
                            : Colors.black.withValues(alpha: 0.1),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: isDarkMode
                            ? Colors.white.withValues(alpha: 0.1)
                            : Colors.black.withValues(alpha: 0.1),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFF0EA5E9), width: 2),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                onPressed: onBrowse,
                icon: const Icon(Icons.folder_outlined, size: 20),
                label: Text(loc.t('welcome.directories.browse')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0EA5E9),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(AppLocalizations loc, bool isDarkMode) {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: isDarkMode ? const Color(0xFF1A1A1A) : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDarkMode
                ? Colors.white.withValues(alpha: 0.1)
                : Colors.black.withValues(alpha: 0.1),
          ),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (_currentStep > 0)
            OutlinedButton.icon(
              onPressed: _previousStep,
              icon: const Icon(Icons.arrow_back),
              label: Text(loc.t('welcome.actions.back')),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                side: BorderSide(color: Colors.grey[400]!),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            )
          else
            const SizedBox(),
          _buildStepCounter(loc),
          FilledButton.icon(
            // Nothing to set up without a game, so the Games step needs one.
            onPressed: _currentStep == 1 && _picked.isEmpty ? null : _nextStep,
            icon: Icon(_currentStep == _totalSteps - 1 ? Icons.check : Icons.arrow_forward),
            label: Text(
              _currentStep == _totalSteps - 1
                  ? loc.t('welcome.actions.finish')
                  : loc.t('welcome.actions.next'),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0EA5E9),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// "Step n of m" with the skip link beside it.
  Widget _buildStepCounter(AppLocalizations loc) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          loc.t('welcome.step_of', params: {
            'current': '${_currentStep + 1}',
            'total': '$_totalSteps',
          }),
          style: TextStyle(
            fontSize: 14,
            color: Colors.grey[600],
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(width: 16),
        TextButton(
          onPressed: _completeSetup,
          child: Text(
            loc.t('welcome.actions.skip'),
            style: TextStyle(color: Colors.grey[600]),
          ),
        ),
      ],
    );
  }
}
