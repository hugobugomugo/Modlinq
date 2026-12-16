import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../screens/settings/hidden_mods_list.dart';
import '../../screens/settings/path_picker_field.dart';
import '../../screens/settings/settings_widgets.dart';
import '../../utils/state_providers.dart';
import 'deadlock_detection.dart';
import 'deadlock_manager.dart';
import 'deadlock_module.dart';

/// Deadlock's settings page: game folder, mod library, detection, the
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
      _snack('Set the Deadlock folder first');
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
        throw StateError('could not save Deadlock folder');
      }
      if (!await config.setDeadlockLibraryPath(_libraryPath.text)) {
        throw StateError('could not save Mod library');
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
    final browse = loc.t('settings.paths.browse');
    if (browse.isEmpty) throw StateError('browse label missing');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PathPickerField(
          key: const ValueKey('setting-path-game_path_deadlock'),
          label: 'Deadlock folder',
          hint: r'...\steamapps\common\Deadlock',
          controller: _gamePath,
          onBrowse: () => unawaited(_browseGame()),
          browseLabel: browse,
        ),
        const SizedBox(height: 16),
        PathPickerField(
          key: const ValueKey('setting-path-library_path_deadlock'),
          label: 'Mod library',
          hint: '~/.local/share/modlinq/deadlock_mods',
          controller: _libraryPath,
          onBrowse: () => unawaited(_browseLibrary()),
          browseLabel: browse,
        ),
        const SizedBox(height: 16),
        SettingsSaveButton(
          key: const ValueKey('setting-save'),
          onPressed: () => unawaited(_save()),
          label: loc.t('settings.actions.save_configuration'),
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
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('setting-deadlock_detect'),
              onPressed: _detect,
              icon: const Icon(Icons.search, size: 16),
              label: const Text('Detect automatically'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('setting-deadlock_repair_gameinfo'),
              onPressed: () => unawaited(_repairGameinfo()),
              icon: const Icon(Icons.healing_rounded, size: 16),
              label: const Text('Repair gameinfo.gi'),
            ),
          ],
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
