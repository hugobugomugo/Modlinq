import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../screens/settings/hidden_mods_list.dart';
import '../../screens/settings/game_folders_form.dart';
import '../../screens/settings/settings_widgets.dart';
import '../../utils/state_providers.dart';
import 'deadlock_detection.dart';
import 'deadlock_manager.dart';
import 'deadlock_module.dart';

/// Deadlock's settings page: mods folder, game folder, detection, the
/// gameinfo.gi repair and hidden mods.
class DeadlockSettingsPage extends ConsumerStatefulWidget {
  const DeadlockSettingsPage({super.key});

  @override
  ConsumerState<DeadlockSettingsPage> createState() => _DeadlockSettingsPageState();
}

class _DeadlockSettingsPageState extends ConsumerState<DeadlockSettingsPage> {
  static const DeadlockModule _game = DeadlockModule();
  final _gamePath = TextEditingController();
  final _libraryPath = TextEditingController();
  bool _loaded = false;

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
      _gamePath.text = config.deadlockGamePath ?? '';
      _libraryPath.text = DeadlockModManager.resolveLibraryPath(config);
      _loaded = true;
    });
  }

  void _snack(String message) {
    if (message.isEmpty) throw ArgumentError.value(message, 'message');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _browseGame() async {
    final picked = await pickFolder();
    if (picked == null || !mounted) return;
    if (!DeadlockDetection.validate(picked).valid) {
      _snack('Not a Deadlock folder (game/citadel is missing)');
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

  /// Finds Deadlock in a Steam library, so the user rarely has to browse.
  void _detect() {
    if (!_loaded) return;
    final install = DeadlockDetection.autoDetect();
    if (!install.valid) {
      _snack('Deadlock not found in any Steam library');
      return;
    }
    setState(() => _gamePath.text = install.path);
  }

  Future<void> _repairGameinfo() async {
    final config = await ref.read(configServiceProvider.future);
    final manager = DeadlockModManager.fromConfig(config);
    if (!mounted) return;
    if (manager == null) {
      _snack('Set the Deadlock game folder first');
      return;
    }
    try {
      final repaired = await manager.repairGameinfo();
      _snack(repaired ? 'addons search path restored' : 'gameinfo.gi was already fine');
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _save() async {
    if (!_loaded) return;
    try {
      final config = await ref.read(configServiceProvider.future);
      if (!await config.setDeadlockGamePath(_gamePath.text)) {
        throw StateError('could not save the Deadlock game folder');
      }
      if (!await config.setDeadlockLibraryPath(_libraryPath.text)) {
        throw StateError('could not save the Deadlock mods folder');
      }
      if (mounted) showSettingsSaved(context);
    } catch (e) {
      if (mounted) showSettingsError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    final loc = context.loc;
    if (_game.key != 'deadlock') throw StateError('Deadlock page built for ${_game.key}');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GameFoldersForm(
          modsKey: 'library_path_deadlock',
          gameKey: 'game_path_deadlock',
          mods: _libraryPath,
          game: _gamePath,
          gameHint: loc.t('settings.paths.game_hint'),
          onBrowseMods: () => unawaited(_browseLibrary()),
          onBrowseGame: () => unawaited(_browseGame()),
          onDetect: _detect,
          onSave: () => unawaited(_save()),
        ),
        const SizedBox(height: 16),
        _tools(),
        const SizedBox(height: 24),
        const SettingsSectionTitle('Hidden mods'),
        const SizedBox(height: 16),
        const HiddenModsList(key: ValueKey('setting-hidden_mods'), game: _game),
      ],
    );
  }

  Widget _tools() {
    if (!_loaded) throw StateError('tools built before the config loaded');
    if (!mounted) throw StateError('tools built while unmounted');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('setting-deadlock_repair_gameinfo'),
          onPressed: () => unawaited(_repairGameinfo()),
          icon: const Icon(Icons.healing_rounded, size: 16),
          label: const Text('Repair gameinfo.gi'),
        ),
        const SizedBox(height: 8),
        const SettingNote(
          'Deadlock updates overwrite gameinfo.gi and drop the addons search '
          'path, which stops every mod from loading. This puts the line back; '
          'enabling a mod does it automatically anyway.',
        ),
      ],
    );
  }
}
