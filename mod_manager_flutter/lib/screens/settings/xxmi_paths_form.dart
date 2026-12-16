import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_module.dart';
import '../../l10n/app_localizations.dart';
import '../../services/config_service.dart';
import '../../utils/state_providers.dart';
import 'path_picker_field.dart';
import 'settings_widgets.dart';

/// The two folders of an XXMI game (ZZZ or WW) and their Save button.
class XxmiPathsForm extends ConsumerStatefulWidget {
  final GameModule game;

  const XxmiPathsForm({super.key, required this.game});

  @override
  ConsumerState<XxmiPathsForm> createState() => _XxmiPathsFormState();
}

class _XxmiPathsFormState extends ConsumerState<XxmiPathsForm> {
  final _mods = TextEditingController();
  final _save = TextEditingController();
  bool _loaded = false;

  bool get _isZzz => widget.game.type == GameType.zzz;

  String get _modsKey => _isZzz ? 'mods_path' : 'mods_path_ww';
  String get _saveKey => _isZzz ? 'save_mods_path' : 'save_mods_path_ww';

  @override
  void initState() {
    super.initState();
    final type = widget.game.type;
    if (type != GameType.zzz && type != GameType.wutheringWaves) {
      throw ArgumentError.value(type, 'game', 'not an XXMI game');
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _mods.dispose();
    _save.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted || _loaded) return;
    final config = await ref.read(configServiceProvider.future);
    if (!mounted) return;
    setState(() {
      _mods.text = (_isZzz ? config.zzzModsPath : config.wwModsPath) ?? '';
      _save.text = (_isZzz ? config.zzzSaveModsPath : config.wwSaveModsPath) ?? '';
      _loaded = true;
    });
  }

  Future<void> _browse(TextEditingController controller) async {
    if (!_loaded) return;
    final picked = await pickFolder();
    if (picked == null || !mounted) return;
    setState(() => controller.text = picked);
  }

  Future<void> _saveFolders() async {
    if (!_loaded) return;
    final label = context.loc.t('settings.paths.mods');
    try {
      final ConfigService config = await ref.read(configServiceProvider.future);
      final saved = _isZzz
          ? await config.setZzzPaths(_mods.text, _save.text)
          : await config.setWwPaths(_mods.text, _save.text);
      if (!saved) throw StateError('could not save $label');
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
          key: ValueKey('setting-path-$_modsKey'),
          label: loc.t('settings.paths.mods'),
          hint: loc.t('settings.paths.mods_hint'),
          controller: _mods,
          onBrowse: () => unawaited(_browse(_mods)),
          browseLabel: browse,
        ),
        const SizedBox(height: 16),
        PathPickerField(
          key: ValueKey('setting-path-$_saveKey'),
          label: loc.t('settings.paths.save_mods'),
          hint: loc.t('settings.paths.save_mods_hint'),
          controller: _save,
          onBrowse: () => unawaited(_browse(_save)),
          browseLabel: browse,
        ),
        const SizedBox(height: 16),
        SettingsSaveButton(
          key: const ValueKey('setting-save'),
          onPressed: () => unawaited(_saveFolders()),
          label: loc.t('settings.actions.save_configuration'),
        ),
      ],
    );
  }
}
