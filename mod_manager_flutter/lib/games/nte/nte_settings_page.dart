import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../screens/settings/auto_tag_section.dart';
import '../../screens/settings/hidden_mods_list.dart';
import '../../screens/settings/game_folders_form.dart';
import '../../screens/settings/settings_widgets.dart';
import '../../services/nte_game_detection.dart';
import '../../services/nte_mod_manager.dart';
import '../../utils/state_providers.dart';
import '../nte_module.dart';
import 'nte_loader_section.dart';

/// Neverness to Everness' settings page: mods folder, game folder,
/// auto-tag, the mod loader and hidden mods.
class NteSettingsPage extends ConsumerStatefulWidget {
  const NteSettingsPage({super.key});

  @override
  ConsumerState<NteSettingsPage> createState() => _NteSettingsPageState();
}

class _NteSettingsPageState extends ConsumerState<NteSettingsPage> {
  static const NteModule _game = NteModule();
  final _gamePath = TextEditingController();
  final _libraryPath = TextEditingController();
  bool _loaded = false;
  String _savedGamePath = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _gamePath.dispose();
    _libraryPath.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted || _loaded) return;
    final config = await ref.read(configServiceProvider.future);
    if (!mounted) return;
    setState(() {
      _gamePath.text = config.nteGamePath ?? '';
      _libraryPath.text = NteModManager.resolveLibraryPath(config);
      _savedGamePath = config.nteGamePath ?? '';
      _loaded = true;
    });
  }

  Future<void> _browseGame() async {
    final picked = await pickFolder();
    if (picked == null || !mounted) return;
    if (!NteGameDetection.validate(picked).valid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.loc.t('nte.setup.invalid_folder', params: {'game': _game.displayName}),
          ),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
      return;
    }
    setState(() => _gamePath.text = picked);
  }

  Future<void> _browseLibrary() async {
    if (!_loaded) return;
    final picked = await pickFolder();
    if (picked == null || !mounted) return;
    setState(() => _libraryPath.text = picked);
  }

  /// Looks in the launcher's folder and every Steam library.
  void _detect() {
    if (!_loaded) return;
    final install = NteGameDetection.autoDetect();
    if (!install.valid || install.path.isEmpty) {
      final none = context.loc.t('settings.paths.detect_none', params: {'game': _game.displayName});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(none)));
      return;
    }
    setState(() => _gamePath.text = install.path);
  }

  Future<void> _save() async {
    if (!_loaded) return;
    final loc = context.loc;
    try {
      final config = await ref.read(configServiceProvider.future);
      if (!await config.setNteGamePath(_gamePath.text)) {
        throw StateError('could not save ${loc.t('settings.paths.game')}');
      }
      if (!await config.setNteLibraryPath(_libraryPath.text)) {
        throw StateError('could not save ${loc.t('settings.paths.mods')}');
      }
      if (!mounted) return;
      setState(() => _savedGamePath = config.nteGamePath ?? '');
      showSettingsSaved(context);
    } catch (e) {
      if (mounted) showSettingsError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    final loc = context.loc;
    if (_game.key != 'nte') throw StateError('NTE page built for ${_game.key}');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GameFoldersForm(
          modsKey: 'library_path_nte',
          gameKey: 'game_path_nte',
          mods: _libraryPath,
          game: _gamePath,
          gameHint: loc.t('settings.paths.game_hint'),
          onBrowseMods: () => unawaited(_browseLibrary()),
          onBrowseGame: () => unawaited(_browseGame()),
          onDetect: _detect,
          onSave: () => unawaited(_save()),
        ),
        const SizedBox(height: 24),
        SettingsSectionTitle(loc.t('settings.sections.auto_tag')),
        const SizedBox(height: 16),
        const AutoTagSection(key: ValueKey('setting-auto_tag'), game: _game),
        const SizedBox(height: 24),
        KeyedSubtree(
          key: const ValueKey('setting-nte_loader'),
          child: NteLoaderSection(key: ValueKey(_savedGamePath)),
        ),
        const SizedBox(height: 24),
        const SettingsSectionTitle('Hidden mods'),
        const SizedBox(height: 16),
        const HiddenModsList(key: ValueKey('setting-hidden_mods'), game: _game),
      ],
    );
  }
}
