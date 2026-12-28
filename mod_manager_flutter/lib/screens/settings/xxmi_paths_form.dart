import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_module.dart';
import '../../l10n/app_localizations.dart';
import '../../services/config_service.dart';
import '../../services/xxmi_mods_detection.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/state_providers.dart';
import 'game_folders_form.dart';
import 'settings_widgets.dart';

/// The disk scan behind Detect automatically; tests swap it out.
final xxmiModsDetectorProvider = Provider<XxmiModsDetector>((ref) => const XxmiModsDetector());

/// The two folders of an XXMI game (ZZZ, WW, Endfield) and their Save button.
/// Mods folder is Modlinq's library, Game folder the XXMI Mods folder it
/// links into.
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
  bool _detecting = false;

  String get _gameKey => widget.game.key;

  /// The stored key names, which also name the fields: ZZZ's are bare.
  String get _modsKey => _gameKey == 'zzz' ? 'mods_path' : 'mods_path_$_gameKey';
  String get _saveKey => _gameKey == 'zzz' ? 'save_mods_path' : 'save_mods_path_$_gameKey';

  @override
  void initState() {
    super.initState();
    if (!ConfigService.xxmiGames.contains(_gameKey)) {
      throw ArgumentError.value(_gameKey, 'game', 'not an XXMI game');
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
      _mods.text = config.xxmiModsPathOf(_gameKey) ?? '';
      _save.text = config.xxmiSaveModsPathOf(_gameKey) ?? '';
      _loaded = true;
    });
  }

  Future<void> _browse(TextEditingController controller) async {
    if (!_loaded) return;
    final picked = await pickFolder();
    if (picked == null || !mounted) return;
    setState(() => controller.text = picked);
  }

  /// Scans for the game's XXMI Mods folder. One hit fills the field, several
  /// open a picker, none says so.
  Future<void> _detect() async {
    if (!_loaded || _detecting) return;
    setState(() => _detecting = true);
    final List<String> hits;
    try {
      hits = await ref.read(xxmiModsDetectorProvider).detect(_gameKey);
    } catch (e) {
      if (!mounted) return;
      setState(() => _detecting = false);
      showSettingsError(context, e);
      return;
    }
    if (!mounted) return;
    setState(() => _detecting = false);
    if (hits.isEmpty) {
      final none = context.loc.t(
        'settings.paths.detect_none_xxmi',
        params: {'game': widget.game.displayName},
      );
      ScaffoldMessenger.of(context).showSnackBar(hudSnackBar(context, none, failed: true));
      return;
    }
    final picked = hits.length == 1 ? hits.first : await _pick(hits);
    if (picked == null || !mounted) return;
    setState(() => _save.text = picked);
  }

  Future<String?> _pick(List<String> hits) {
    if (hits.length < 2) throw ArgumentError.value(hits.length, 'hits', 'nothing to pick from');
    if (!mounted) throw StateError('picker opened while unmounted');
    final title = context.loc.t(
      'settings.paths.detect_pick',
      params: {'game': widget.game.displayName},
    );
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(title),
        children: [
          for (final hit in hits)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(hit),
              child: Text(hit),
            ),
        ],
      ),
    );
  }

  Future<void> _saveFolders() async {
    if (!_loaded) return;
    final label = context.loc.t('settings.paths.mods');
    try {
      final ConfigService config = await ref.read(configServiceProvider.future);
      final saved = await config.setXxmiPaths(_gameKey, _mods.text, _save.text);
      if (!saved) throw StateError('could not save $label');
      if (mounted) showSettingsSaved(context);
    } catch (e) {
      if (mounted) showSettingsError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    if (_modsKey == _saveKey) throw StateError('both folders share $_modsKey');

    return GameFoldersForm(
      modsKey: _modsKey,
      gameKey: _saveKey,
      mods: _mods,
      game: _save,
      gameHint: context.loc.t(
        'settings.paths.game_hint_xxmi',
        params: {'game': widget.game.displayName},
      ),
      onBrowseMods: () => unawaited(_browse(_mods)),
      onBrowseGame: () => unawaited(_browse(_save)),
      onDetect: () => unawaited(_detect()),
      onSave: () => unawaited(_saveFolders()),
      detecting: _detecting,
    );
  }
}
