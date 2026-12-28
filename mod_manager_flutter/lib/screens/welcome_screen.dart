import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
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
import '../theme/hud_colors.dart';
import '../theme/hud_text.dart';
import '../theme/hud_widgets.dart';
import 'components/title_bar.dart';
import 'settings/path_picker_field.dart';
import 'settings/settings_widgets.dart';

class WelcomeScreen extends ConsumerStatefulWidget {
  final VoidCallback onComplete;

  const WelcomeScreen({super.key, required this.onComplete});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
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

  @override
  void initState() {
    super.initState();
    _picked.addAll(_installerChoice());

    _selectedLanguage = ref.read(localeProvider).languageCode;
  }

  @override
  void dispose() {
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
      setState(() => _currentStep++);
    } else {
      unawaited(_completeSetup());
    }
  }

  void _previousStep() {
    if (_currentStep > 0) setState(() => _currentStep--);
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(hudSnackBar(context, 'Error: $e', failed: true));
      }
    }
  }

  Future<void> _pickInto(TextEditingController controller) async {
    final result = await FilePicker.getDirectoryPath();
    if (result != null) {
      setState(() => controller.text = result);
    }
  }

  /// Puts a found install into [field], or says that there is none.
  void _takeInstall(TextEditingController field, {required bool valid, required String path}) {
    if (!mounted) return;
    if (valid && path.isEmpty) throw StateError('found an install without a path');
    if (valid) setState(() => field.text = path);
    final loc = context.loc;
    ScaffoldMessenger.of(context).showSnackBar(
      hudSnackBar(
        context,
        valid
            ? loc.t('welcome.directories.detect_found', params: {'path': path})
            : loc.t('welcome.directories.detect_none'),
        failed: !valid,
      ),
    );
  }

  void _detectNteInstall() {
    final install = NteGameDetection.autoDetect();
    _takeInstall(_nteGamePathController, valid: install.valid, path: install.path);
  }

  /// Looks for Deadlock in the Steam libraries.
  void _detectDeadlockInstall() {
    final install = DeadlockDetection.autoDetect();
    _takeInstall(_deadlockGamePathController, valid: install.valid, path: install.path);
  }

  /// Probes the launcher's fixed install folder, inside every Wine / Proton
  /// prefix on Linux.
  void _detectSilverPalaceInstall() {
    final install = SilverPalaceDetection.autoDetect();
    _takeInstall(_spGamePathController, valid: install.valid, path: install.path);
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
    if (_currentStep < 0 || _currentStep >= _totalSteps) throw StateError('no step $_currentStep');

    return Scaffold(
      body: Column(
        children: [
          // The window has no frame of its own.
          const TitleBar(),
          Expanded(
            child: SingleChildScrollView(
              child: _column(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ..._buildHeader(loc),
                    const SizedBox(height: 28),
                    ..._buildCurrentStep(loc),
                  ],
                ),
                const EdgeInsets.fromLTRB(20, 40, 20, 24),
              ),
            ),
          ),
          const Divider(),
          _column(_buildFooter(loc), const EdgeInsets.fromLTRB(20, 10, 20, 10)),
        ],
      ),
    );
  }

  /// Header, step and buttons share one column, so their edges line up.
  static Widget _column(Widget child, EdgeInsets padding) {
    if (!padding.isNonNegative) throw ArgumentError.value(padding, 'padding');
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 640 + padding.horizontal),
        child: Padding(padding: padding, child: child),
      ),
    );
  }

  List<Widget> _buildHeader(AppLocalizations loc) {
    final title = loc.t('welcome.title');
    if (title.isEmpty) throw StateError('welcome title missing');
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: HudText.heading.copyWith(color: HudColors.of(context).strong),
            ),
          ),
          SegmentBar(filled: _currentStep + 1, segments: _totalSteps),
          const SizedBox(width: 8),
          HudLabel(
            loc.t(
              'welcome.step_of',
              params: {'current': '${_currentStep + 1}', 'total': '$_totalSteps'},
            ),
          ),
        ],
      ),
      const SizedBox(height: 4),
      SettingNote(loc.t('welcome.subtitle')),
    ];
  }

  List<Widget> _buildCurrentStep(AppLocalizations loc) => switch (_currentStep) {
    0 => _buildLanguageStep(loc),
    1 => _buildGamesStep(loc),
    2 => _buildDirectoriesStep(loc),
    _ => _stepText(loc.t('welcome.complete.title'), loc.t('welcome.complete.description')),
  };

  /// What a step is about, above its controls.
  static List<Widget> _stepText(String title, String text) {
    if (title.isEmpty || text.isEmpty) throw ArgumentError('a step needs a title and a text');
    return [
      Semantics(header: true, child: Text(title, style: HudText.title)),
      const SizedBox(height: 2),
      SettingNote(text),
      const SizedBox(height: 12),
    ];
  }

  List<Widget> _buildLanguageStep(AppLocalizations loc) {
    final languageOptions = {
      'en': loc.t('language_names.en'),
    };
    if (!mounted) throw StateError('language step built while unmounted');

    return [
      ..._stepText(loc.t('welcome.language.title'), loc.t('welcome.language.description')),
      for (final entry in languageOptions.entries)
        HudNavEntry(
          label: entry.value,
          selected: _selectedLanguage == entry.key,
          onPressed: () {
            setState(() => _selectedLanguage = entry.key);
            ref.read(localeProvider.notifier).setValue(Locale(entry.key));
          },
        ),
    ];
  }

  List<Widget> _buildGamesStep(AppLocalizations loc) {
    if (GameRegistry.modules.isEmpty) throw StateError('no games registered');
    return [
      ..._stepText(loc.t('welcome.games.title'), loc.t('welcome.games.description')),
      for (final module in GameRegistry.modules)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: HudTickRow(
            value: _picked.contains(module.key),
            label: module.displayName,
            onChanged: (ticked) => setState(() {
              final _ = ticked ? _picked.add(module.key) : _picked.remove(module.key);
            }),
          ),
        ),
    ];
  }

  List<Widget> _buildDirectoriesStep(AppLocalizations loc) {
    final games = _pickedGames;
    if (games.isEmpty) return const [];
    return [
      ..._stepText(
        loc.t('welcome.directories.title'),
        '${loc.t('welcome.directories.description')}. ${loc.t('welcome.directories.tabs_hint')}',
      ),
      // Keyed by the picks, so going back and changing them builds a fresh
      // tab controller of the right length.
      DefaultTabController(
        key: ValueKey(games.join(',')),
        length: games.length,
        animationDuration: Duration.zero,
        child: Column(
          children: [
            _buildGameTabBar(games),
            const SizedBox(height: 16),
            SizedBox(
              height: 220,
              child: TabBarView(
                children: [
                  for (final game in games) SingleChildScrollView(child: _buildGameTab(game, loc)),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }

  /// One tab per game, ticked once its folders are filled in.
  Widget _buildGameTabBar(List<GameType> games) {
    if (games.isEmpty) throw ArgumentError('no games to show');
    final accent = HudColors.of(context).accent;
    return TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      labelPadding: EdgeInsets.zero,
      tabs: [
        for (final game in games)
          Tab(
            height: 32,
            // Whole pixels, or the codes come out blurred.
            child: SizedBox(
              width: 88,
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Text(game.shortLabel),
                  if (_isConfigured(game)) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.check_sharp, size: 12, color: accent),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// The folders of one game under its name.
  Widget _buildGameTab(GameType game, AppLocalizations loc) {
    final fields = switch (game) {
      GameType.deadlock => [
        _pathField(
          loc,
          'Deadlock folder',
          r'...\steamapps\common\Deadlock',
          _deadlockGamePathController,
        ),
        _detectButton(loc, _detectDeadlockInstall),
      ],
      GameType.silverPalace => [
        _pathField(
          loc,
          'Silver Palace folder',
          r'...\SilverPalaceLauncherGlobal\Silver Palace',
          _spGamePathController,
        ),
        _detectButton(loc, _detectSilverPalaceInstall),
      ],
      GameType.nte => [
        _pathField(
          loc,
          loc.t('welcome.directories.nte_game_label'),
          loc.t('welcome.directories.nte_game_hint'),
          _nteGamePathController,
        ),
        _detectButton(loc, _detectNteInstall),
        _pathField(
          loc,
          loc.t('welcome.directories.nte_library_label'),
          loc.t('welcome.directories.nte_library_hint'),
          _nteLibraryPathController,
        ),
      ],
      GameType.zzz => _migotoFields(loc, _modsPathController, _saveModsPathController),
      GameType.wutheringWaves => _migotoFields(loc, _wwModsPathController, _wwSaveModsPathController),
      GameType.endfield => _migotoFields(loc, _efModsPathController, _efSaveModsPathController),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [Text(game.displayName, style: HudText.title), ...fields],
    );
  }

  /// ZZZ, Wuthering Waves and Endfield: a library folder and an XXMI mods
  /// folder.
  List<Widget> _migotoFields(
    AppLocalizations loc,
    TextEditingController mods,
    TextEditingController links,
  ) {
    if (identical(mods, links)) throw ArgumentError('both folders share a field');
    return [
      _pathField(
        loc,
        loc.t('welcome.directories.mods_label'),
        loc.t('welcome.directories.mods_hint'),
        mods,
      ),
      _pathField(
        loc,
        loc.t('welcome.directories.save_mods_label'),
        loc.t('welcome.directories.save_mods_hint'),
        links,
      ),
    ];
  }

  Widget _pathField(
    AppLocalizations loc,
    String label,
    String hint,
    TextEditingController controller,
  ) => PathPickerField(
    label: label,
    hint: hint,
    controller: controller,
    onBrowse: () => unawaited(_pickInto(controller)),
    browseLabel: loc.t('welcome.directories.browse'),
  );

  static Widget _detectButton(AppLocalizations loc, VoidCallback onPressed) =>
      OutlinedButton(onPressed: onPressed, child: Text(loc.t('welcome.directories.detect')));

  Widget _buildFooter(AppLocalizations loc) {
    final last = _currentStep == _totalSteps - 1;
    if (!mounted) throw StateError('footer built while unmounted');
    return Row(
      children: [
        if (_currentStep > 0)
          OutlinedButton(onPressed: _previousStep, child: Text(loc.t('welcome.actions.back'))),
        const Spacer(),
        TextButton(
          onPressed: () => unawaited(_completeSetup()),
          child: Text(loc.t('welcome.actions.skip')),
        ),
        const SizedBox(width: 8),
        FilledButton(
          // Nothing to set up without a game, so the Games step needs one.
          onPressed: _currentStep == 1 && _picked.isEmpty ? null : _nextStep,
          child: Text(loc.t(last ? 'welcome.actions.finish' : 'welcome.actions.next')),
        ),
      ],
    );
  }
}
