import 'dart:io';

import 'package:path/path.dart' as p;

import '../games/game_module.dart';
import '../games/game_registry.dart';
import '../services/app_log.dart';
import '../services/config_service.dart';
import 'pack_contents.dart';
import 'pack_store.dart';

/// Game files that versions before packs bundled inside the app, relative to
/// `<installDir>/data/flutter_assets/assets/`.
const List<String> _oldBundledEntries = [
  'characters',
  'characters_ww',
  'characters_nte',
  'characters_deadlock',
  'characters_sp',
  'nte_loader',
  'nte_bundled',
  'integrity.json',
];

/// The games an existing user keeps after the update: any game with a path
/// set, enabled mods, or that is selected, unless they had hidden it.
List<String> wantedGames(ConfigService config) {
  final hidden = config.hiddenGames;
  if (hidden.length > 64) throw StateError('game_hidden has ${hidden.length} entries');
  final current = config.currentGame;
  if (current.isEmpty) throw StateError('current game is empty');

  final wanted = <String>[];
  for (final module in GameRegistry.modules) {
    if (hidden.contains(module.key)) continue;
    final used = module.isConfigured(config) ||
        _hasPath(config, module.key) ||
        _hasEnabledMods(config, module.key) ||
        module.key == current;
    if (used) wanted.add(module.key);
  }
  return wanted;
}

bool _hasPath(ConfigService config, String key) {
  if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key', 'not a game');
  final paths = switch (key) {
    'zzz' => [config.zzzModsPath, config.zzzSaveModsPath],
    'ww' => [config.wwModsPath, config.wwSaveModsPath],
    'endfield' => [config.xxmiModsPathOf(key), config.xxmiSaveModsPathOf(key)],
    _ => [config.gamePathOf(key), config.libraryPathOf(key)],
  };
  if (paths.length != 2) throw StateError('expected two paths for $key');
  for (final path in paths) {
    if ((path ?? '').trim().isNotEmpty) return true;
  }
  return false;
}

bool _hasEnabledMods(ConfigService config, String key) {
  if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key', 'not a game');
  final count = switch (key) {
    'zzz' => config.zzzActiveMods.length,
    'ww' => config.wwActiveMods.length,
    'nte' => config.nteEnabledMods.length,
    'deadlock' => config.deadlockSlots.length,
    'sp' => config.enabledModsOf('sp').length,
    'endfield' => config.xxmiActiveModsOf(key).length,
    _ => throw StateError('no enabled-mods setting for $key'),
  };
  if (count < 0) throw StateError('negative mod count for $key');
  return count > 0;
}

/// What the start-up pass found.
class StartupResult {
  /// True when this start turned an old config into `installed_games`.
  final bool migrated;

  /// State of every installed game's pack.
  final Map<String, PackStatus> statuses;

  /// Packs to fetch now, in game order.
  final List<String> toInstall;

  const StartupResult({required this.migrated, required this.statuses, required this.toInstall});
}

/// Runs once per app start, before any pack is installed: migrates an old
/// config, clears what older versions left behind and checks every pack.
///
/// It never writes into a game folder and only ever adds `installed_games`
/// and removes `game_hidden`; paths, enabled mods and libraries stay as
/// they are.
class PackStartup {
  final ConfigService _config;
  final PackStore _store;
  final String _appDataPath;
  final String _installDir;
  final String _appVersion;

  PackStartup({
    required ConfigService config,
    required PackStore store,
    required String appDataPath,
    required String installDir,
    required String appVersion,
  }) : _config = config,
       _store = store,
       _appDataPath = appDataPath,
       _installDir = installDir,
       _appVersion = appVersion {
    if (appDataPath.trim().isEmpty) throw ArgumentError.value(appDataPath, 'appDataPath');
    if (installDir.trim().isEmpty) throw ArgumentError.value(installDir, 'installDir');
    if (appVersion.isEmpty) throw ArgumentError.value(appVersion, 'appVersion');
  }

  Future<StartupResult> run() async {
    final migrated = await _migrate();
    await _deleteQuietly(p.join(_appDataPath, 'bundled'));
    await _deleteOldAssets();

    final installed = GameRegistry.installed(_config);
    if (installed.length > packKeys.length) throw StateError('more games installed than exist');
    // Null means nobody decided yet (first run): nothing to compare against.
    if (_config.installedGames != null) {
      final _ = await _store.removeLeftovers({for (final module in installed) module.key});
    }

    final statuses = <String, PackStatus>{};
    final toInstall = <String>[];
    for (final module in installed) {
      final status = await _verify(module);
      statuses[module.key] = status;
      final fetch = status.state == PackState.outdated || (migrated && status.state != PackState.ok);
      if (fetch) toInstall.add(module.key);
    }
    return StartupResult(migrated: migrated, statuses: statuses, toInstall: toInstall);
  }

  /// Writes `installed_games` for a config from before packs. `game_hidden`
  /// is only removed once the new list is saved, so a failed write loses
  /// nothing and the next start tries again.
  Future<bool> _migrate() async {
    if (_config.installedGames != null || _config.isFirstRun) return false;

    final wanted = wantedGames(_config);
    if (wanted.length > packKeys.length) throw StateError('more games wanted than exist');
    if (!await _config.setInstalledGames(wanted)) {
      AppLog.error('Could not save the installed games during migration');
      return false;
    }
    if (!await _config.removeKeys(const ['game_hidden'])) {
      AppLog.warn('Could not remove game_hidden after migration');
    }
    AppLog.info('Migrated to game packs', details: 'installed: ${wanted.join(', ')}');
    return true;
  }

  Future<PackStatus> _verify(GameModule module) async {
    if (!packKeys.contains(module.key)) throw StateError('no pack for ${module.key}');
    try {
      return await _store.verify(module.key, _appVersion);
    } catch (e, stack) {
      AppLog.error('Checking pack ${module.key} failed', error: e, stack: stack);
      return PackStatus(PackState.damaged, '$e');
    }
  }

  /// Old game files inside the install folder. Program Files needs
  /// elevation, so a failure is logged and left to the installer.
  Future<void> _deleteOldAssets() async {
    final assets = p.join(_installDir, 'data', 'flutter_assets', 'assets');
    if (!p.isAbsolute(assets)) throw StateError('install folder is not absolute: $_installDir');
    if (!await Directory(assets).exists()) return;

    for (final name in _oldBundledEntries) {
      await _deleteQuietly(p.join(assets, name));
    }
  }

  static Future<void> _deleteQuietly(String path) async {
    if (path.trim().isEmpty) throw ArgumentError.value(path, 'path');
    if (!p.isAbsolute(path)) throw ArgumentError.value(path, 'path', 'must be absolute');

    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    try {
      final _ = type == FileSystemEntityType.directory
          ? await Directory(path).delete(recursive: true)
          : await File(path).delete();
    } on FileSystemException catch (e) {
      AppLog.warn('Could not delete old game files at $path', details: '$e');
    }
  }
}
