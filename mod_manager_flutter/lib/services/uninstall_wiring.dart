import 'dart:io';

import 'package:path/path.dart' as p;

import '../games/game_module.dart';
import '../games/game_registry.dart';
import '../utils/path_helper.dart';
import 'app_log.dart';
import 'app_remover.dart';
import 'config_service.dart';
import 'uninstall_service.dart';
import 'update_service.dart';

/// Builds an [UninstallService] against the real installation.
///
/// Kept out of [UninstallService] so that stays testable without a game, a
/// config store or a platform service.
class UninstallWiring {
  static Future<UninstallService> forApp(ConfigService config) async {
    final labels = _gameLabels(config);

    return UninstallService(
      appDataDir: Directory(PathHelper.getAppDataPath()),
      libraryDirs: _libraryDirs(config),
      installKind: await UpdateService.detectInstallKind(),
      gameInjectionLabels: labels,
      removeGameInjections: labels.isEmpty
          ? null
          : () => _removeInjections(config),
      startAppRemoval: AppRemover.start,
    );
  }

  /// The mod libraries: kept when only the settings go, deleted when the user
  /// says so. A 3DMigoto game's library is a folder the user picked. Outside
  /// the app's own data it is theirs, so it is not on the list.
  static List<Directory> _libraryDirs(ConfigService config) {
    final appData = p.canonicalize(PathHelper.getAppDataPath());
    final paths = <String>{};
    for (final module in GameRegistry.modules) {
      final path = module.libraryPath(config);
      if (path == null || path.trim().isEmpty) continue;
      final ours = p.isWithin(appData, p.canonicalize(path));
      if (ours || module.caps.usesPakMods) paths.add(path);
    }

    return paths
        .map(Directory.new)
        .where((dir) => dir.existsSync())
        .toList();
  }

  /// Game folders an uninstall would touch, shown in the confirmation.
  static List<String> _gameLabels(ConfigService config) => [
    if (config.nteGamePath case final path? when path.isNotEmpty)
      'Neverness to Everness: $path',
    if (config.deadlockGamePath case final path? when path.isNotEmpty)
      'Deadlock: $path',
    if (config.gamePathOf('sp') case final path? when path.isNotEmpty)
      'Silver Palace: $path',
    if (config.zzzSaveModsPath case final path? when path.isNotEmpty)
      'Zenless Zone Zero: $path',
    if (config.wwSaveModsPath case final path? when path.isNotEmpty)
      'Wuthering Waves: $path',
    if (config.xxmiSaveModsPathOf('endfield') case final path? when path.isNotEmpty)
      'Arknights: Endfield: $path',
  ];

  /// Undoes every game-side change. One game failing never stops the others:
  /// a locked folder for one title must not leave the others patched.
  static Future<void> _removeInjections(ConfigService config) async {
    final failures = <String>[];
    if (GameRegistry.modules.length > 64) throw StateError('too many games');

    for (final module in GameRegistry.modules) {
      await _attempt(failures, module, config);
    }

    if (failures.isNotEmpty) {
      throw StateError('could not fully clean: ${failures.join('; ')}');
    }
  }

  static Future<void> _attempt(
    List<String> failures,
    GameModule module,
    ConfigService config,
  ) async {
    if (module.key.isEmpty) throw ArgumentError('module without key');
    try {
      await module.removeGameChanges(config);
    } catch (e, stack) {
      failures.add('${module.shortLabel} ($e)');
      AppLog.error('Uninstall cleanup failed for ${module.shortLabel}', error: e, stack: stack);
    }
  }
}
