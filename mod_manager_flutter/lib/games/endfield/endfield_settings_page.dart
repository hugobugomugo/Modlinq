import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../screens/settings/auto_tag_section.dart';
import '../../screens/settings/hidden_mods_list.dart';
import '../../screens/settings/settings_widgets.dart';
import '../../screens/settings/xxmi_paths_form.dart';
import 'endfield_module.dart';

/// Arknights: Endfield's settings page: folders, persistence, auto-tag and
/// hidden mods.
class EndfieldSettingsPage extends StatelessWidget {
  const EndfieldSettingsPage({super.key});

  static const EndfieldModule _game = EndfieldModule();

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    if (_game.key != 'endfield') throw StateError('Endfield page built for ${_game.key}');
    if (!context.mounted) throw StateError('Endfield page built while unmounted');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const XxmiPathsForm(game: _game),
        const SizedBox(height: 16),
        const SymlinkInfo(key: ValueKey('setting-symlink_info')),
        const SizedBox(height: 24),
        const GamePersistModSettingsRow(
          key: ValueKey('setting-persist_mod_settings_endfield'),
          game: _game,
        ),
        const SizedBox(height: 24),
        SettingsSectionTitle(loc.t('settings.sections.auto_tag')),
        const SizedBox(height: 16),
        const AutoTagSection(key: ValueKey('setting-auto_tag'), game: _game),
        const SizedBox(height: 24),
        const SettingsSectionTitle('Hidden mods'),
        const SizedBox(height: 16),
        const HiddenModsList(key: ValueKey('setting-hidden_mods'), game: _game),
      ],
    );
  }
}
