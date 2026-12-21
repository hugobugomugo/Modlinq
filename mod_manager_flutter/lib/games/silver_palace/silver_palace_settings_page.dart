import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../screens/settings/hidden_mods_list.dart';
import '../../screens/settings/path_picker_field.dart';
import '../../screens/settings/settings_widgets.dart';
import '../../utils/state_providers.dart';
import 'everlight_section.dart';
import 'silver_palace_detection.dart';
import 'silver_palace_module.dart';

/// Silver Palace's settings page: game folder, detection and hidden mods.
class SilverPalaceSettingsPage extends ConsumerStatefulWidget {
  const SilverPalaceSettingsPage({super.key});

  @override
  ConsumerState<SilverPalaceSettingsPage> createState() => _SilverPalaceSettingsPageState();
}

class _SilverPalaceSettingsPageState extends ConsumerState<SilverPalaceSettingsPage> {
  static const SilverPalaceModule _game = SilverPalaceModule();
  final _gamePath = TextEditingController();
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
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted || _loaded) return;
    final config = await ref.read(configServiceProvider.future);
    if (!mounted) return;
    setState(() {
      _gamePath.text = config.gamePathOf(_game.key) ?? '';
      _savedGamePath = _gamePath.text;
      _loaded = true;
    });
  }

  void _snack(String message) {
    if (message.isEmpty) throw ArgumentError.value(message, 'message');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _browse() async {
    final picked = await pickFolder();
    if (picked == null || !mounted) return;
    if (!SilverPalaceDetection.validate(picked).valid) {
      _snack('Not a Silver Palace folder (SilverPalace/Content/Paks is missing)');
      return;
    }
    setState(() => _gamePath.text = picked);
  }

  /// Probes the launcher's fixed folder in every Wine / Proton prefix. A
  /// prefix kept outside Steam and the usual launchers needs Browse.
  void _detect() {
    if (!_loaded) return;
    final install = SilverPalaceDetection.autoDetect();
    if (!install.valid || install.path.isEmpty) {
      _snack('Silver Palace not found in any Wine or Proton prefix');
      return;
    }
    setState(() => _gamePath.text = install.path);
  }

  Future<void> _save() async {
    if (!_loaded) return;
    try {
      final config = await ref.read(configServiceProvider.future);
      if (!await config.setGamePathOf(_game.key, _gamePath.text)) {
        throw StateError('could not save the Silver Palace folder');
      }
      if (!mounted) return;
      setState(() => _savedGamePath = config.gamePathOf(_game.key) ?? '');
      showSettingsSaved(context);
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
          key: const ValueKey('setting-path-game_path_sp'),
          label: 'Silver Palace folder',
          hint: r'...\SilverPalaceLauncherGlobal\Silver Palace',
          controller: _gamePath,
          onBrowse: () => unawaited(_browse()),
          browseLabel: browse,
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('setting-sp_detect'),
          onPressed: _detect,
          icon: const Icon(Icons.search, size: 16),
          label: const Text('Detect automatically'),
        ),
        const SizedBox(height: 16),
        SettingsSaveButton(
          key: const ValueKey('setting-save'),
          onPressed: () => unawaited(_save()),
          label: loc.t('settings.actions.save_configuration'),
        ),
        const SizedBox(height: 24),
        KeyedSubtree(
          key: const ValueKey('setting-everlight'),
          child: EverlightSection(key: ValueKey('everlight-$_savedGamePath')),
        ),
        const SizedBox(height: 24),
        const SettingsSectionTitle('Hidden mods'),
        const SizedBox(height: 16),
        const HiddenModsList(key: ValueKey('setting-hidden_mods'), game: _game),
      ],
    );
  }
}
