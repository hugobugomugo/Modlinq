import '../models/nte_mod.dart';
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
  Future<Map<String, String>> setActive(List<String> modNames, bool active) {
    if (modNames.contains('')) throw ArgumentError.value(modNames, 'modNames');
    _checkSelected();
    return manager.setModsActive(modNames, active, reload: false);
  }

  /// The manager works on the selected game. After a game switch it would
  /// link this game's mods into the other one.
  void _checkSelected() {
    if (config.currentGame != gameKey) {
      throw StateError('Another game was selected in the meantime');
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
  Future<Map<String, String>> setActive(
    List<String> modNames,
    bool active,
  ) async {
    if (modNames.contains('')) throw ArgumentError.value(modNames, 'modNames');
    if (modNames.isEmpty) return const {};
    try {
      return reasonsOf(await manager.setAllEnabled(modNames, active));
    } catch (e, stack) {
      AppLog.error('Could not switch $modNames', error: e, stack: stack);
      return {for (final name in modNames) name: '$e'};
    }
  }

  /// Why mods were not changed, by name.
  static Map<String, String> reasonsOf(NteApplyResult result) => {
    ...result.errors,
    for (final name in result.locked)
      name: 'Its files are in use, close the game first',
  };
}
