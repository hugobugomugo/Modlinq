import '../games/deadlock/deadlock_installer.dart';
import '../games/game_registry.dart';
import '../games/silver_palace/silver_palace_manager.dart';
import '../models/game_type.dart';
import '../services/config_service.dart';
import '../services/nte_mod_installer.dart';
import 'file_scan.dart';

/// Everything the mod checks need from the settings of one game. Plain
/// values, because the checks run in an isolate of their own.
class ModCheckInput {
  final GameType game;
  final String libraryRoot;

  /// The folder the game loads its mods from.
  final String gameTarget;

  /// The game's install folder. Null for linked mods, which only ever touch
  /// [gameTarget].
  final String? gameRoot;

  /// Where plugins go, next to the game binary. Pak games only.
  final String? asiTarget;

  /// The mods that are on, going by the settings.
  final Set<String> enabled;
  final Map<String, String> categories;

  /// Deadlock's load order.
  final Map<String, int> slots;

  /// Library names of the mods installed from the marketplace.
  final Set<String> marketplaceMods;

  ModCheckInput({
    required this.game,
    required this.libraryRoot,
    required this.gameTarget,
    this.gameRoot,
    this.asiTarget,
    this.enabled = const {},
    this.categories = const {},
    this.slots = const {},
    this.marketplaceMods = const {},
  }) {
    if (libraryRoot.trim().isEmpty || gameTarget.trim().isEmpty) {
      throw ArgumentError('${game.key}: the mod folders are needed');
    }
    if (layout != ModLayout.links && (gameRoot ?? '').trim().isEmpty) {
      throw ArgumentError('${game.key}: the game folder is needed');
    }
    if (layout == ModLayout.pakCopies && (asiTarget ?? '').trim().isEmpty) {
      throw ArgumentError('${game.key}: the plugin folder is needed');
    }
  }

  ModLayout get layout => modLayoutOf(game);

  /// Null while the folders of [game] are not set, or no longer hold it.
  static ModCheckInput? read(GameType game, ConfigService config) {
    final module = GameRegistry.of(game);
    final library = module.libraryPath(config);
    final folder = module.gameFolder(config);
    if (library == null || library.trim().isEmpty) return null;
    if (folder == null || folder.trim().isEmpty) return null;

    final installs = config.marketplaceInstalls(game.key);
    final fromMarketplace = installs.values.nonNulls.toSet();
    switch (modLayoutOf(game)) {
      case ModLayout.links:
        return ModCheckInput(
          game: game,
          libraryRoot: library,
          gameTarget: folder,
          enabled: config.xxmiActiveModsOf(game.key).toSet(),
          marketplaceMods: fromMarketplace,
        );
      case ModLayout.deadlockSlots:
        final slots = config.deadlockSlots;
        return ModCheckInput(
          game: game,
          libraryRoot: library,
          gameTarget: DeadlockModInstaller.addonsDirOf(folder),
          gameRoot: folder,
          enabled: slots.keys.toSet(),
          slots: slots,
          marketplaceMods: fromMarketplace,
        );
      case ModLayout.pakCopies:
        final installer = game == GameType.silverPalace
            ? SilverPalaceModManager.fromConfig(config)?.installer
            : NteModInstaller(folder);
        if (installer == null) return null;
        return ModCheckInput(
          game: game,
          libraryRoot: library,
          gameTarget: installer.pakTarget,
          gameRoot: installer.gameRoot,
          asiTarget: installer.asiTarget,
          enabled: config.enabledModsOf(game.key).toSet(),
          categories: config.modCategoriesOf(game.key),
          marketplaceMods: fromMarketplace,
        );
    }
  }
}
