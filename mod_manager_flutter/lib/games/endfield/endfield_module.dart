import 'package:flutter/widgets.dart';

import '../../models/game_type.dart';
import '../../services/config_service.dart';
import '../game_module.dart';
import '../mod_links.dart';
import 'endfield_settings_page.dart';

/// Arknights: Endfield, modded through EFMI: mod folders linked into
/// XXMI's `EFMI/Mods`, the same way as ZZZ and WW.
class EndfieldModule extends GameModule {
  const EndfieldModule();

  @override
  GameType get type => GameType.endfield;

  @override
  String get shortLabel => 'EF';

  @override
  Widget buildSettingsPage() => const EndfieldSettingsPage();

  @override
  String get displayName => 'Arknights: Endfield';

  @override
  String get sidebarName => 'Endfield';

  @override
  int get marketplaceGameId => 21842;

  @override
  int get marketplaceCharactersId => 42770;

  @override
  GameCaps get caps => const GameCaps(hasCharacters: true);

  @override
  bool isConfigured(ConfigService config) =>
      (config.xxmiModsPathOf(key) ?? '').isNotEmpty;

  @override
  List<String> get processNames => const ['Endfield.exe'];

  @override
  AntiCheatNotice get antiCheatNotice => const AntiCheatNotice(
    id: 'endfield_anticheat',
    title: 'Arknights: Endfield ships Anti-Cheat Expert',
    text: 'Anti-Cheat Expert may flag EFMI mods. No bans from them are '
        'confirmed, and the publisher has not said whether mods are allowed. '
        'Enabling mods is at your own risk.',
  );

  @override
  List<String> get settingsKeys => const [
    'save_mods_path_endfield',
    'active_mods_endfield',
    'hidden_mods_endfield',
    'persist_mod_settings_endfield',
    'notice_shown_endfield_anticheat',
  ];

  @override
  List<String> get libraryKeys => const [
    'mods_path_endfield',
    'mod_character_tags_endfield',
    'favorite_mods_endfield',
    'marketplace_installed_endfield',
    'marketplace_installed_at_endfield',
    'marketplace_updates_endfield',
    'mod_profiles_endfield',
  ];

  @override
  String? gameFolder(ConfigService config) {
    final path = config.xxmiSaveModsPathOf(key);
    return path == null || path.trim().isEmpty ? null : path;
  }

  @override
  String? libraryPath(ConfigService config) {
    final path = config.xxmiModsPathOf(key);
    return path == null || path.isEmpty ? null : path;
  }

  @override
  Future<void> removeGameChanges(ConfigService config) =>
      removeModLinks(config.xxmiSaveModsPathOf(key));
}
