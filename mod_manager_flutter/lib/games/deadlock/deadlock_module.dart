import 'package:flutter/widgets.dart';

import '../../models/game_type.dart';
import '../../services/config_service.dart';
import '../game_module.dart';
import 'deadlock_gameinfo.dart';
import 'deadlock_manager.dart';
import 'deadlock_settings_page.dart';

class DeadlockModule extends GameModule {
  const DeadlockModule();

  @override
  GameType get type => GameType.deadlock;

  @override
  String get shortLabel => 'DL';

  @override
  Widget buildSettingsPage() => const DeadlockSettingsPage();

  @override
  String get displayName => 'Deadlock';

  @override
  int get marketplaceGameId => 20948;

  @override
  int get marketplaceCharactersId => 33295;

  /// `.vpk` archives copied into `citadel/addons`, which the engine only reads
  /// after `gameinfo.gi` has been patched — hence [GameCaps.needsLoader].
  @override
  GameCaps get caps => const GameCaps(usesPakMods: true, needsLoader: true);

  @override
  bool isConfigured(ConfigService config) =>
      (config.deadlockGamePath ?? '').isNotEmpty;

  @override
  List<String> get processNames => const ['deadlock.exe'];

  @override
  List<String> get settingsKeys => const ['game_path_deadlock', 'hidden_mods_deadlock'];

  @override
  List<String> get libraryKeys => const [
    'library_path_deadlock',
    'mod_categories_deadlock',
    'slots_deadlock',
    'favorite_mods_deadlock',
    'marketplace_installed_deadlock',
    'marketplace_installed_at_deadlock',
    'marketplace_updates_deadlock',
    'mod_profiles_deadlock',
  ];

  @override
  String? gameFolder(ConfigService config) {
    final path = config.deadlockGamePath;
    return path == null || path.trim().isEmpty ? null : path;
  }

  @override
  String? libraryPath(ConfigService config) => DeadlockModManager.resolveLibraryPath(config);

  @override
  Future<String?> loaderProblem(ConfigService config) async {
    final path = gameFolder(config);
    if (path == null) return null;
    final gameinfo = DeadlockGameinfo(path);
    if (!gameinfo.exists || gameinfo.isPatched) return null;
    return 'gameinfo.gi lost its addons entry';
  }

  /// Takes the vpks out of `citadel/addons`, then restores `gameinfo.gi`
  /// last, so the search path only goes away once nothing needs it.
  @override
  Future<void> removeGameChanges(ConfigService config) async {
    final manager = DeadlockModManager.fromConfig(config);
    if (manager == null) return;

    final mods = manager.listMods();
    if (mods.length > 100000) throw StateError('library too large to clean');
    for (final mod in mods) {
      if (!mod.enabled) continue;
      final result = await manager.setEnabled(mod.name, false);
      if (result.errors.isNotEmpty) throw StateError(result.errors.values.first);
    }

    manager.gameinfo.unpatch();
  }
}
