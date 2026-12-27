import 'package:flutter/widgets.dart';

import '../../models/game_type.dart';
import '../../services/config_service.dart';
import '../game_module.dart';
import 'silver_palace_manager.dart';
import 'silver_palace_settings_page.dart';

class SilverPalaceModule extends GameModule {
  const SilverPalaceModule();

  @override
  GameType get type => GameType.silverPalace;

  @override
  String get shortLabel => 'SP';

  @override
  Widget buildSettingsPage() => const SilverPalaceSettingsPage();

  @override
  String get displayName => 'Silver Palace';

  @override
  int get marketplaceGameId => 24145;

  /// Pak mods copied into `Content/Paks/~mods`. Unlike NTE and Deadlock the
  /// game reads them without a loader or patched config.
  @override
  GameCaps get caps => const GameCaps(usesPakMods: true);

  @override
  bool isConfigured(ConfigService config) =>
      (config.gamePathOf(key) ?? '').isNotEmpty;

  @override
  List<String> get processNames => const ['SilverPalaceClient-Win64-Shipping.exe'];

  @override
  AntiCheatNotice get antiCheatNotice => const AntiCheatNotice(
    id: 'sp_anticheat',
    title: 'Silver Palace ships AntiCheatExpert',
    text: 'Pak mods are widely used for this game, but the anti-cheat can '
        'still flag them. Enabling mods is at your own risk.',
  );

  @override
  List<String> get settingsKeys => const [
    'game_path_sp',
    'enabled_mods_sp',
    'hidden_mods_sp',
    'notice_shown_sp_anticheat',
    'notice_shown_$loaderNoticeId',
  ];

  @override
  List<String> get libraryKeys => const [
    'library_path_sp',
    'mod_categories_sp',
    'favorite_mods_sp',
    'marketplace_installed_sp',
    'marketplace_installed_at_sp',
    'marketplace_updates_sp',
    'mod_profiles_sp',
  ];

  @override
  String? gameFolder(ConfigService config) {
    final path = config.gamePathOf(key);
    return path == null || path.trim().isEmpty ? null : path;
  }

  @override
  String? libraryPath(ConfigService config) => SilverPalaceModManager.resolveLibraryPath(config);

  /// Takes Modlinq's paks back out of `~mods`.
  @override
  Future<void> removeGameChanges(ConfigService config) async {
    final manager = SilverPalaceModManager.fromConfig(config);
    if (manager == null) return;

    final mods = manager.listMods();
    if (mods.length > 100000) throw StateError('library too large to clean');
    final stuck = <String>[];
    for (final mod in mods) {
      if (!mod.enabled) continue;
      final result = await manager.setEnabled(mod.name, false);
      if (result.hasFailures) stuck.add(mod.name);
    }
    if (stuck.isNotEmpty) throw StateError('still installed: ${stuck.join(', ')}');
  }
}

/// Remembered once the user read why pak mods stopped loading.
const String loaderNoticeId = 'sp_loader_1019';

/// Shown once when Silver Palace is opened.
const String loaderNoticeText =
    'Since game patch 1.0.1.9 (December 2026), Silver Palace no longer loads '
    'pak mods from ~mods. Mods only load through a loader that injects code '
    'into the game, such as Everlight (Aurora) or Silverium.\n\n'
    'AntiCheatExpert can detect injected code, so that carries a ban risk. '
    'Modlinq injects nothing: mods you enable here are copied into the game, '
    'but the game ignores them.';

/// Whether opening [game] must first explain the loader requirement: only
/// for Silver Palace, and only until read once.
bool needsLoaderNotice(GameType game, ConfigService config) {
  if (game != GameType.silverPalace) return false;
  return !config.noticeShown(loaderNoticeId);
}
