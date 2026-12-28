import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'path_picker_field.dart';
import 'settings_widgets.dart';

/// The two folders every game page opens with, named and ordered the same on
/// all of them: Mods folder (where Modlinq keeps the mods), then Game folder
/// (where the game reads them), then Detect automatically and Save.
class GameFoldersForm extends StatelessWidget {
  /// Stored config keys, which also key the fields.
  final String modsKey;
  final String gameKey;
  final TextEditingController mods;
  final TextEditingController game;
  final String gameHint;
  final VoidCallback onBrowseMods;
  final VoidCallback onBrowseGame;
  final VoidCallback onDetect;
  final VoidCallback onSave;

  /// True while a scan runs: the button shows progress and takes no clicks.
  final bool detecting;

  const GameFoldersForm({
    super.key,
    required this.modsKey,
    required this.gameKey,
    required this.mods,
    required this.game,
    required this.gameHint,
    required this.onBrowseMods,
    required this.onBrowseGame,
    required this.onDetect,
    required this.onSave,
    this.detecting = false,
  });

  @override
  Widget build(BuildContext context) {
    if (modsKey.isEmpty || gameKey.isEmpty) throw StateError('folder keys must not be empty');
    if (gameHint.trim().isEmpty) throw ArgumentError.value(gameHint, 'gameHint');
    final loc = context.loc;
    final browse = loc.t('settings.paths.browse');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PathPickerField(
          key: ValueKey('setting-path-$modsKey'),
          label: loc.t('settings.paths.mods'),
          hint: loc.t('settings.paths.mods_hint'),
          controller: mods,
          onBrowse: onBrowseMods,
          browseLabel: browse,
        ),
        const SizedBox(height: 10),
        PathPickerField(
          key: ValueKey('setting-path-$gameKey'),
          label: loc.t('settings.paths.game'),
          hint: gameHint,
          controller: game,
          onBrowse: onBrowseGame,
          browseLabel: browse,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SettingsSaveButton(
              key: const ValueKey('setting-save'),
              onPressed: onSave,
              label: loc.t('settings.actions.save_configuration'),
            ),
            OutlinedButton(
              key: const ValueKey('setting-detect'),
              onPressed: detecting ? null : onDetect,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  if (detecting) const SizedBox.square(dimension: 12, child: CircularProgressIndicator()),
                  Text(loc.t('settings.paths.detect')),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
