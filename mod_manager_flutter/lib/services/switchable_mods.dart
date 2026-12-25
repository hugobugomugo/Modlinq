import 'app_log.dart';
import 'config_service.dart';
import 'mod_manager_service.dart';
import 'mod_profiles.dart';
import 'nte_mods_adapter.dart';

/// Mods that are linked into an XXMI Mods folder.
class XxmiSwitchableMods implements SwitchableMods {
  final ModManagerService manager;
  final ConfigService config;
  final String gameKey;

  XxmiSwitchableMods({
    required this.manager,
    required this.config,
    required this.gameKey,
  }) {
    if (!ConfigService.xxmiGames.contains(gameKey)) {
      throw ArgumentError.value(gameKey, 'gameKey', 'not an XXMI game');
    }
  }

  @override
  Future<Set<String>> installed() async {
    _checkSelected();
    return (await manager.scanMods()).toSet();
  }

  @override
  Future<Set<String>> active() async {
    _checkSelected();
    final names = await manager.scanMods();
    if (names.length > ModProfileSwitcher.maxMods) {
      throw StateError('library too large');
    }
    return {
      for (final name in names)
        if (await manager.isModActive(name)) name,
    };
  }

  @override
  Future<bool> setActive(String modName, bool active) {
    if (modName.isEmpty) throw ArgumentError.value(modName, 'modName');
    _checkSelected();
    return active
        ? manager.activateMod(modName, reload: false)
        : manager.deactivateMod(modName, reload: false);
  }

  /// The manager works on the selected game. After a game switch it would
  /// link this game's mods into the other one.
  void _checkSelected() {
    if (config.currentGame != gameKey) {
      throw StateError('The game was changed, the profile is not finished');
    }
  }
}

/// Mods that are copied into the game folder.
class PakSwitchableMods implements SwitchableMods {
  final FileModManager manager;

  const PakSwitchableMods(this.manager);

  @override
  Future<Set<String>> installed() async => {
    for (final mod in manager.listMods()) mod.name,
  };

  @override
  Future<Set<String>> active() async => {
    for (final mod in manager.listMods())
      if (mod.enabled) mod.name,
  };

  @override
  Future<bool> setActive(String modName, bool active) async {
    if (modName.isEmpty) throw ArgumentError.value(modName, 'modName');
    try {
      final result = await manager.setEnabled(modName, active);
      return result.locked.isEmpty && result.errors.isEmpty;
    } catch (e, stack) {
      AppLog.error('Could not switch "$modName"', error: e, stack: stack);
      return false;
    }
  }
}
