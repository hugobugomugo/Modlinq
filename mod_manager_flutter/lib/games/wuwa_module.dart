import 'package:flutter/widgets.dart';

import '../models/game_type.dart';
import '../services/config_service.dart';
import 'game_module.dart';
import 'mod_links.dart';
import 'wuwa/wuwa_settings_page.dart';

class WuwaModule extends GameModule {
  const WuwaModule();

  @override
  GameType get type => GameType.wutheringWaves;

  @override
  String get shortLabel => 'WW';

  @override
  Widget buildSettingsPage() => const WuwaSettingsPage();

  @override
  String get displayName => 'Wuthering Waves';

  @override
  String get sidebarName => 'Wuthering';

  @override
  int get marketplaceGameId => 20357;

  @override
  int get marketplaceCharactersId => 29524;

  @override
  GameCaps get caps => const GameCaps(hasCharacters: true);

  @override
  bool isConfigured(ConfigService config) =>
      (config.wwModsPath ?? '').isNotEmpty;

  @override
  List<String> get processNames => const ['Client-Win64-Shipping.exe'];

  @override
  List<String> get settingsKeys =>
      const ['save_mods_path_ww', 'active_mods_ww', 'hidden_mods_ww', 'persist_mod_settings_ww'];

  @override
  List<String> get libraryKeys => const [
    'mods_path_ww',
    'mod_character_tags_ww',
    'favorite_mods_ww',
    'marketplace_installed_ww',
    'marketplace_installed_at_ww',
    'marketplace_updates_ww',
    'mod_profiles_ww',
  ];

  @override
  String? gameFolder(ConfigService config) {
    final path = config.wwSaveModsPath;
    return path == null || path.trim().isEmpty ? null : path;
  }

  @override
  String? libraryPath(ConfigService config) {
    final path = config.wwModsPath;
    return path == null || path.isEmpty ? null : path;
  }

  @override
  Future<void> removeGameChanges(ConfigService config) =>
      removeModLinks(config.wwSaveModsPath);
}
