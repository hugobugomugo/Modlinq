import 'package:flutter/widgets.dart';

import '../models/game_type.dart';
import '../services/config_service.dart';
import 'game_module.dart';
import 'mod_links.dart';
import 'zzz/zzz_settings_page.dart';

class ZzzModule extends GameModule {
  const ZzzModule();

  @override
  GameType get type => GameType.zzz;

  @override
  String get shortLabel => 'ZZZ';

  @override
  Widget buildSettingsPage() => const ZzzSettingsPage();

  @override
  String get displayName => 'Zenless Zone Zero';

  @override
  String get sidebarName => 'Zenless';

  @override
  int get marketplaceGameId => 19567;

  @override
  int get marketplaceCharactersId => 30305;

  @override
  GameCaps get caps => const GameCaps(hasCharacters: true, hasF10Reload: true);

  /// 3DMigoto needs both the mods folder it watches and the folder mods are
  /// stored in.
  @override
  bool isConfigured(ConfigService config) =>
      (config.zzzModsPath ?? '').isNotEmpty;

  @override
  List<String> get processNames => const ['ZenlessZoneZero.exe'];

  @override
  List<String> get settingsKeys =>
      const ['save_mods_path', 'active_mods', 'hidden_mods_zzz', 'persist_mod_settings_zzz'];

  @override
  List<String> get libraryKeys => const [
    'mods_path',
    'mod_character_tags',
    'favorite_mods',
    'marketplace_installed_zzz',
    'marketplace_installed_at_zzz',
    'marketplace_updates_zzz',
    'mod_profiles_zzz',
  ];

  @override
  String? gameFolder(ConfigService config) {
    final path = config.zzzSaveModsPath;
    return path == null || path.trim().isEmpty ? null : path;
  }

  @override
  String? libraryPath(ConfigService config) {
    final path = config.zzzModsPath;
    return path == null || path.isEmpty ? null : path;
  }

  @override
  Future<void> removeGameChanges(ConfigService config) =>
      removeModLinks(config.zzzSaveModsPath);
}
