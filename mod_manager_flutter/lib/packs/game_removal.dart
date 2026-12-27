import 'dart:io';

import 'package:path/path.dart' as p;

import '../games/game_module.dart';
import '../games/game_registry.dart';
import '../models/game_type.dart';
import '../services/app_log.dart';
import '../services/config_service.dart';
import '../services/game_process_watch.dart';
import 'pack_contents.dart';
import 'pack_store.dart';

/// What a removal did. [done] and [failed] name the steps; a failed step
/// never stopped the ones after it.
class RemovalReport {
  final List<String> done;
  final Map<String, String> failed;
  final bool refusedRunning;

  const RemovalReport({required this.done, required this.failed, required this.refusedRunning});
}

/// Takes one game out of Modlinq: the changes in its folder, its settings,
/// its pack and, only when asked, its mod library.
class GameRemoval {
  final ConfigService _config;
  final PackStore _store;
  final GameProcessWatch _processes;
  final List<String> _protectedPaths;
  final String? _home;

  /// [protectedPaths] are folders a library may never be or contain: the app
  /// data folder and the install folder. Every game's folder and every
  /// other library are added on top. [home] overrides `$HOME` and
  /// `$USERPROFILE` in tests.
  GameRemoval({
    required ConfigService config,
    required PackStore store,
    GameProcessWatch? processes,
    required List<String> protectedPaths,
    String? home,
  }) : _config = config,
       _store = store,
       _processes = processes ?? GameProcessWatch(),
       _protectedPaths = protectedPaths,
       _home = home {
    if (protectedPaths.isEmpty) throw ArgumentError('protectedPaths must not be empty');
    if (protectedPaths.length > 64) throw ArgumentError('too many protected paths');
  }

  Future<RemovalReport> remove(GameModule module, {required bool keepMods}) async {
    if (await _isRunning(module)) {
      return const RemovalReport(done: [], failed: {}, refusedRunning: true);
    }

    final done = <String>[];
    final failed = <String, String>{};
    _record(done, failed, 'game changes', await _undoGameChanges(module));
    if (!keepMods) _record(done, failed, 'library', await _deleteLibrary(module));
    _record(done, failed, 'settings', await _removeSettings(module, keepMods));
    _record(done, failed, 'rail', await _dropFromRail(module.key));
    _record(done, failed, 'selection', await _moveSelection(module));
    _record(done, failed, 'pack', await _deletePack(module.key));
    _record(done, failed, 'installed', await _dropInstalled(module.key));

    if (done.length + failed.length < 6) throw StateError('removal skipped a step');
    return RemovalReport(done: done, failed: failed, refusedRunning: false);
  }

  /// False for an empty path, a filesystem root, the home folder (both
  /// `$HOME` and `$USERPROFILE`), any of [protectedPaths], and any folder
  /// that contains one of them.
  static bool isSafeToDelete(String path, List<String> protectedPaths, {String? home}) {
    if (path.trim().isEmpty) return false;
    if (protectedPaths.length > 64) return false;

    final target = p.normalize(p.absolute(path));
    if (p.rootPrefix(target) == target || p.split(target).length < 2) return false;

    final env = Platform.environment;
    final homes = home != null ? [home] : [?env['HOME'], ?env['USERPROFILE']];
    final guarded = [...homes, ...protectedPaths];
    for (final guard in guarded) {
      if (guard.trim().isEmpty) continue;
      final folder = p.normalize(p.absolute(guard));
      if (p.equals(target, folder) || p.isWithin(target, folder)) return false;
    }
    return true;
  }

  static void _record(List<String> done, Map<String, String> failed, String step, String? error) {
    if (step.isEmpty) throw ArgumentError.value(step, 'step');
    if (error == null) {
      done.add(step);
      return;
    }
    failed[step] = error;
    AppLog.warn('Game removal step "$step" failed', details: error);
  }

  Future<bool> _isRunning(GameModule module) async {
    final names = module.processNames;
    if (names.length > 16) throw StateError('too many process names for ${module.key}');
    for (final name in names) {
      if (await _processes.isRunning(name)) return true;
    }
    return false;
  }

  Future<String?> _undoGameChanges(GameModule module) async {
    try {
      await module.removeGameChanges(_config);
      return null;
    } catch (e, stack) {
      AppLog.error('Undoing game changes failed for ${module.key}', error: e, stack: stack);
      return '$e';
    }
  }

  Future<String?> _deleteLibrary(GameModule module) async {
    final error = await _deleteMods(module);
    if (error != null) return error;
    final forgotten = await _config.libraryHashes?.deleteGame(module.key);
    return forgotten == false ? 'file records are still there' : null;
  }

  Future<String?> _deleteMods(GameModule module) async {
    try {
      final path = module.libraryPath(_config);
      if (path == null || path.isEmpty) return null;
      final dir = Directory(path);
      if (!await dir.exists()) return null;

      final resolved = await dir.resolveSymbolicLinks();
      final guarded = [..._protectedPaths, ..._gameFolders(module, path)];
      final safe = isSafeToDelete(path, guarded, home: _home) &&
          isSafeToDelete(resolved, guarded, home: _home);
      if (!safe) return 'refused: $path';

      final _ = await dir.delete(recursive: true);
      return null;
    } catch (e) {
      return '$e';
    }
  }

  /// What deleting [library] must not take along: every other game's
  /// library and game folder, and [module]'s own game folder unless it is
  /// the library itself.
  List<String> _gameFolders(GameModule module, String library) {
    if (library.trim().isEmpty) throw ArgumentError.value(library, 'library');
    if (GameRegistry.modules.length > 16) throw StateError('too many games');
    final own = p.normalize(p.absolute(library));

    final folders = <String>[];
    for (final other in GameRegistry.modules) {
      final isSelf = other.key == module.key;
      final otherLibrary = isSelf ? null : other.libraryPath(_config);
      final game = other.gameFolder(_config);
      if (otherLibrary != null && otherLibrary.trim().isNotEmpty) folders.add(otherLibrary);
      if (game == null || game.trim().isEmpty) continue;
      if (isSelf && p.equals(p.normalize(p.absolute(game)), own)) continue;
      folders.add(game);
    }
    return folders;
  }

  Future<String?> _removeSettings(GameModule module, bool keepMods) async {
    final keys = [...module.settingsKeys, if (!keepMods) ...module.libraryKeys];
    if (keys.isEmpty) return 'no settings declared for ${module.key}';
    try {
      final removed = await _config.removeKeys(keys);
      return removed ? null : 'some settings could not be removed';
    } catch (e) {
      return '$e';
    }
  }

  Future<String?> _dropFromRail(String key) async {
    if (GameRegistry.byKey(key) == null) return 'unknown game $key';
    try {
      final order = [..._config.gameOrder]..remove(key);
      final favorites = [..._config.gameFavorites]..remove(key);
      if (order.length > 64 || favorites.length > 64) return 'rail settings have too many entries';
      final ok = await _config.setGameOrder(order) &&
          await _config.setGameFavorites(favorites) &&
          await _config.setGameCategory(key, null);
      return ok ? null : 'rail settings could not be saved';
    } catch (e) {
      return '$e';
    }
  }

  Future<String?> _moveSelection(GameModule module) async {
    if (GameRegistry.byKey(module.key) == null) return 'unknown game ${module.key}';
    try {
      if (_config.currentGame != module.key) return null;
      final next = GameRegistry.fallbackGame(_config, module.type);
      if (next == module.type) return 'the selection would stay on the removed game';
      final ok = next == null
          ? await _config.removeKeys(const ['current_game'])
          : await _config.setCurrentGame(next.key);
      return ok ? null : 'selection could not be moved';
    } catch (e) {
      return '$e';
    }
  }

  Future<String?> _deletePack(String key) async {
    if (!packKeys.contains(key)) return 'no pack for $key';
    if (_store.root.trim().isEmpty) return 'no pack folder';
    try {
      return await _store.delete(key) ? null : 'pack folder is still there';
    } catch (e) {
      return '$e';
    }
  }

  Future<String?> _dropInstalled(String key) async {
    if (GameRegistry.byKey(key) == null) return 'unknown game $key';
    try {
      final installed = [...?_config.installedGames]..remove(key);
      if (installed.length > 64) return 'game list has ${installed.length} entries';
      return await _config.setInstalledGames(installed) ? null : 'game list could not be saved';
    } catch (e) {
      return '$e';
    }
  }
}
