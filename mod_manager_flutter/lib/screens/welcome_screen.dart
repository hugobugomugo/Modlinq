import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import '../services/api_service.dart';
import '../games/deadlock/deadlock_detection.dart';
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
  final int _totalSteps = 3;
  
  String _selectedLanguage = 'en';
  final _modsPathController = TextEditingController();
  final _saveModsPathController = TextEditingController();
  final _wwModsPathController = TextEditingController();
  final _wwSaveModsPathController = TextEditingController();
  final _nteGamePathController = TextEditingController();
  final _deadlockGamePathController = TextEditingController();
  final _nteLibraryPathController = TextEditingController();
  late TabController _gameTabController;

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
    
    _gameTabController = TabController(length: GameType.values.length, vsync: this);

    unawaited(_fadeController.forward());
    unawaited(_slideController.forward());

    _selectedLanguage = ref.read(localeProvider).languageCode;
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _slideController.dispose();
    _gameTabController.dispose();
    _modsPathController.dispose();
    _saveModsPathController.dispose();
    _wwModsPathController.dispose();
    _wwSaveModsPathController.dispose();
    _nteGamePathController.dispose();
    _deadlockGamePathController.dispose();
    _nteLibraryPathController.dispose();
    super.dispose();
  }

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

      if (_nteGamePathController.text.isNotEmpty) {
        await config.setNteGamePath(_nteGamePathController.text);
      }
      if (_nteLibraryPathController.text.isNotEmpty) {
        await config.setNteLibraryPath(_nteLibraryPathController.text);
      }
      if (_deadlockGamePathController.text.isNotEmpty) {
        await config.setDeadlockGamePath(_deadlockGamePathController.text);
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
        return _buildDirectoriesStep(loc, isDarkMode);
      case 2:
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
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF0EA5E9).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                Icons.language,
                size: 64,
                color: const Color(0xFF0EA5E9),
              ),
            ),
            const SizedBox(height: 32),
            Text(
              loc.t('welcome.language.title'),
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: isDarkMode ? Colors.white : Colors.black87,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Text(
              loc.t('welcome.language.description'),
              style: TextStyle(
                fontSize: 16,
                color: Colors.grey[600],
              ),
              textAlign: TextAlign.center,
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
                  children: languageOptions.entries.map((entry) {
                    final isSelected = _selectedLanguage == entry.key;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: InkWell(
                        onTap: () {
                          setState(() => _selectedLanguage = entry.key);
                          ref.read(localeProvider.notifier).setValue(Locale(entry.key));
                        },
                        borderRadius: BorderRadius.circular(16),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            gradient: isSelected
                                ? const LinearGradient(
                                    colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                                  )
                                : null,
                            color: isSelected
                                ? null
                                : (isDarkMode
                                    ? const Color(0xFF1A1A1A)
                                    : Colors.white),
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
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                                color: isSelected ? Colors.white : Colors.grey[600],
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(
                                  entry.value,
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
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDirectoriesStep(AppLocalizations loc, bool isDarkMode) {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 700),
        padding: const EdgeInsets.all(32),
        child: SingleChildScrollView(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF0EA5E9).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.folder_special,
                  size: 64,
                  color: const Color(0xFF0EA5E9),
                ),
              ),
              const SizedBox(height: 32),
              Text(
                loc.t('welcome.directories.title'),
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: isDarkMode ? Colors.white : Colors.black87,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Text(
                loc.t('welcome.directories.description'),
                style: TextStyle(
                  fontSize: 16,
                  color: Colors.grey[600],
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Text(
                loc.t('welcome.directories.tabs_hint'),
                style: TextStyle(fontSize: 13, color: Colors.grey[600]),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              TabBar(
                controller: _gameTabController,
                labelColor: const Color(0xFF0EA5E9),
                unselectedLabelColor: Colors.grey[600],
                indicatorColor: const Color(0xFF0EA5E9),
                tabs: [
                  for (final game in GameType.values)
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
              ),
              const SizedBox(height: 24),
              SizedBox(
                height: 260,
                child: TabBarView(
                  controller: _gameTabController,
                  children: [
                    for (final game in GameType.values)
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
    if (game == GameType.deadlock) {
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
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _detectDeadlockInstall,
              icon: const Icon(Icons.search, size: 18),
              label: Text(loc.t('welcome.directories.detect')),
            ),
          ),
        ],
      );
    }

    if (game == GameType.nte) {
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
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _detectNteInstall,
              icon: const Icon(Icons.search, size: 18),
              label: Text(loc.t('welcome.directories.detect')),
            ),
          ),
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

    final isZzz = game == GameType.zzz;
    return Column(
      children: [
        _buildPathField(
          label: '${game.displayName} — ${loc.t('welcome.directories.mods_label')}',
          hint: loc.t('welcome.directories.mods_hint'),
          controller: isZzz ? _modsPathController : _wwModsPathController,
          onBrowse: isZzz
              ? _pickModsPath
              : () => _pickInto(_wwModsPathController),
          isDarkMode: isDarkMode,
          loc: loc,
        ),
        const SizedBox(height: 24),
        _buildPathField(
          label: '${game.displayName} — ${loc.t('welcome.directories.save_mods_label')}',
          hint: loc.t('welcome.directories.save_mods_hint'),
          controller: isZzz ? _saveModsPathController : _wwSaveModsPathController,
          onBrowse: isZzz
              ? _pickSaveModsPath
              : () => _pickInto(_wwSaveModsPathController),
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
          Row(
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
          ),
          FilledButton.icon(
            onPressed: _nextStep,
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
}
