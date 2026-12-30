import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as path;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/character_info.dart';
import '../models/keybind_info.dart';
import '../core/constants.dart';
import '../integrity/library_hashes.dart';
import '../utils/state_providers.dart';
import '../utils/cancellation_token.dart';
import '../utils/path_helper.dart';
import 'config_service.dart';
import 'platform_service.dart';
import 'platform_service_factory.dart';
import 'ini_parser_service.dart';
import '../utils/endfield_characters.dart';
import 'app_log.dart';

typedef ScannedMod = ({String name, bool active, String? image});

/// [stale] are the links in the game whose mod is not in the library.
typedef LibraryScan = ({List<ScannedMod> mods, List<String> stale});

class ModManagerService {
  final ConfigService _configService;
  final PlatformService _platformService;
  final ProviderContainer _container;
  final IniParserService _iniParser;

  ModManagerService(this._configService, this._container)
      : _platformService = PlatformServiceFactory.getInstance(),
        _iniParser = IniParserService();

  String? get modsPath => _configService.modsPath;
  String? get saveModsPath => _configService.saveModsPath;

  /// File records of the selected game's library.
  LibraryHashes? get _hashes =>
      _configService.libraryHashes?.forGame(_configService.currentGame);

  /// Tells the file check that an ini of [modName] was changed by Modlinq.
  void recordIniWrite(String modName, String iniPath) {
    final library = modsPath;
    if (library == null || modName.isEmpty) return;
    final modDir = path.join(library, modName);
    if (path.isWithin(modDir, iniPath)) _hashes?.rehashFile(modDir, iniPath);
  }

  Future<(bool, String)> validatePaths() => _validatePaths(modsPath, saveModsPath);

  Future<(bool, String)> _validatePaths(String? mods, String? saveMods) async {
    if (mods == null || mods.isEmpty || saveMods == null || saveMods.isEmpty) {
      return (false, 'Paths not configured. Set them in Settings.');
    }

    final modsDir = Directory(mods);
    if (!await modsDir.exists()) {
      return (false, 'Mods folder does not exist: $mods');
    }

    final saveModsDir = Directory(saveMods);
    if (await saveModsDir.exists()) {
      final stat = await saveModsDir.stat();
      if (stat.type != FileSystemEntityType.directory) {
        return (false, 'Links path exists but is not a folder: $saveMods');
      }
    }

    return (true, '');
  }

  Future<List<String>> scanMods() async {
    try {
      final (valid, _) = await validatePaths();
      if (!valid) return [];

      final modsDir = Directory(modsPath!);
      if (!await modsDir.exists()) return [];

      final mods = <String>[];
      await for (final entity in modsDir.list()) {
        if (entity is Directory) {
          final name = path.basename(entity.path);
          if (!name.startsWith('.') && !name.startsWith('__')) {
            mods.add(name);
          }
        }
      }

      return mods;
    } catch (e) {
      return [];
    }
  }

  /// Collects display info for every mod in the library. Pass [cancelled] to
  /// drop a result that is no longer wanted, such as after a game switch.
  Future<List<ModInfo>> getModsInfo({CancellationToken? cancelled}) async {
    if (CancellationToken.isCancelledOrNull(cancelled)) return [];
    final images = PathHelper.getModImagesPath(game: _configService.currentGame);
    final links = saveModsPath;
    try {
      final (:mods, :stale) = await _readSelected(images);
      if (CancellationToken.isCancelledOrNull(cancelled)) return [];

      // An empty list is more likely a drive that is not mounted than a user
      // without mods, and taking the links out would switch everything off.
      if (mods.isNotEmpty && links != null) await _dropLinks(links, stale);
      final favorites = _configService.favoriteMods.toSet();
      return [
        for (final mod in mods)
          ModInfo(
            id: mod.name,
            name: mod.name,
            characterId: 'unknown',
            isActive: mod.active,
            imagePath: mod.image,
            isFavorite: favorites.contains(mod.name),
          ),
      ];
    } catch (e) {
      AppLog.error('Could not read the mod library', error: e);
      return [];
    }
  }

  /// The mods of the selected game that are linked into it.
  Future<Set<String>> activeNames() async {
    final (:mods, stale: _) = await _readSelected(null);
    return {
      for (final mod in mods)
        if (mod.active) mod.name,
    };
  }

  Future<LibraryScan> _readSelected(String? images) async {
    final library = modsPath;
    final links = saveModsPath;
    final (valid, _) = await _validatePaths(library, links);
    if (!valid || library == null || links == null) {
      return (mods: const <ScannedMod>[], stale: const <String>[]);
    }
    return _readLibrary(library, links, images);
  }

  /// Reads the whole library in one go, away from the UI: there every single
  /// file lookup waits for a turn of the event loop, and the thousands a large
  /// library needs add up to many seconds. [images] holds the covers the user
  /// set; without it no covers are looked up.
  static Future<LibraryScan> _readLibrary(
    String library,
    String links,
    String? images,
  ) => Isolate.run(() async {
    final platform = PlatformServiceFactory.getInstance();
    final names = [
      for (final entity in Directory(library).listSync())
        if (entity is Directory && !_isHidden(entity.path))
          path.basename(entity.path),
    ];
    final mods = <ScannedMod>[];
    for (final name in names) {
      final link = path.join(links, name);
      final there =
          FileSystemEntity.typeSync(link) != FileSystemEntityType.notFound;
      mods.add((
        name: name,
        active: there && await platform.isModLink(link),
        image: images == null
            ? null
            : _coverOf(path.join(library, name), path.join(images, '$name.png')),
      ));
    }

    final known = names.toSet();
    final folder = Directory(links);
    final stale = [
      if (folder.existsSync())
        for (final entity in folder.listSync(followLinks: false))
          if (entity is Link && !known.contains(path.basename(entity.path)))
            path.basename(entity.path),
    ];
    return (mods: mods, stale: stale);
  });

  static bool _isHidden(String folder) {
    final name = path.basename(folder);
    return name.startsWith('.') || name.startsWith('__');
  }

  /// The cover the user set wins over whatever the mod folder ships.
  static String? _coverOf(String folder, String own) {
    if (File(own).existsSync()) return own;
    for (final name in AppConstants.imageFileNames) {
      final shipped = path.join(folder, name);
      if (File(shipped).existsSync()) return shipped;
    }
    return null;
  }

  /// Takes out links whose mod left the library.
  Future<void> _dropLinks(String links, List<String> names) async {
    for (final name in names) {
      try {
        Link(path.join(links, name)).deleteSync();
      } on FileSystemException catch (e) {
        AppLog.warn('Could not remove the stale link "$name"', details: e);
        continue;
      }
      if (!await _configService.removeActiveMod(name)) {
        AppLog.warn('Could not save that "$name" is off');
      }
    }
  }

  Future<bool> isModActive(String modName) async {
    try {
      if (saveModsPath == null) return false;

      final linkPath = path.join(saveModsPath!, modName);
      final exists = await FileSystemEntity.type(linkPath) != FileSystemEntityType.notFound;
      if (!exists) return false;

      return await _platformService.isModLink(linkPath);
    } catch (e) {
      return false;
    }
  }

  /// [reload] false leaves out the F10 key, for callers that switch many mods.
  Future<bool> activateMod(String modName, {bool reload = true}) async =>
      (await setModsActive([modName], true, reload: reload)).isEmpty;

  Future<bool> deactivateMod(String modName, {bool reload = true}) async =>
      (await setModsActive([modName], false, reload: reload)).isEmpty;

  /// Switches [names] on or off with one config write and, unless [reload] is
  /// false, one F10. Returns why the ones that failed did, by name. A mod that
  /// is off already counts as switched off.
  Future<Map<String, String>> setModsActive(
    List<String> names,
    bool active, {
    bool reload = true,
  }) async {
    if (names.isEmpty) return const {};
    // Read before the first await: a game switch meanwhile must not link this
    // game's mods into the other one.
    final game = _configService.currentGame;
    final library = modsPath;
    final links = saveModsPath;
    final (valid, problem) = await validatePaths();
    if (active && !valid) return {for (final name in names) name: problem};
    if (links == null || links.isEmpty) return const {};

    final (:switched, :failed, :log) = await _switchLinks(
      library ?? '',
      links,
      names,
      active,
    );
    for (final entry in log) {
      AppLog.write(entry.level, entry.message, details: entry.details);
    }
    if (failed.length == names.length) return failed;

    final done = names.where((name) => !failed.containsKey(name));
    if (!await _configService.setModsActive(game, done, active)) {
      AppLog.warn('Could not save the active mods of $game');
    }
    // The ini files below belong to the game that is selected now.
    if (switched.isEmpty || _configService.currentGame != game) return failed;

    await _carryPersistStates(switched, active);
    if (reload) final _ = await reloadGameIfWanted();
    return failed;
  }

  /// Keeps or resets the ini values of [names], which were just switched.
  Future<void> _carryPersistStates(List<String> names, bool active) async {
    final keep = _configService.effectivePersistModSettings(_configService.currentGame);
    if (keep && !active) return _snapshotModPersistStates(names);
    for (final name in names) {
      if (!active) {
        await _resetModPersistDefaults(name);
      } else if (keep) {
        await _restoreModPersistState(name);
      } else {
        await _clearD3dxUserIniEntries(name);
      }
    }
  }

  /// Presses F10 in the game when the user has that switched on, and returns
  /// whether it did. It only reaches 3DMigoto in ZZZ.
  Future<bool> reloadGameIfWanted() async =>
      _container.read(autoF10ReloadProvider) &&
      _container.read(selectedGameProvider) == GameType.zzz &&
      await _platformService.sendF10ToGame();

  /// Links [names] from [library] into [links], or takes their links out.
  /// Static and fed only strings, so the closure cannot drag anything
  /// unsendable into the isolate.
  static Future<
    ({List<String> switched, Map<String, String> failed, List<LogEntry> log})
  >
  _switchLinks(String library, String links, List<String> names, bool active) =>
      Isolate.run(() async {
        final platform = PlatformServiceFactory.getInstance();
        final switched = <String>[];
        final failed = <String, String>{};
        if (active) {
          try {
            Directory(links).createSync(recursive: true);
          } on FileSystemException catch (e) {
            AppLog.error('Could not create $links', error: e);
          }
        }

        for (final name in names) {
          final link = path.join(links, name);
          final source = path.join(library, name);
          if (!active && !await platform.isModLink(link)) continue;
          if (active && !Directory(source).existsSync()) {
            failed[name] = 'Mod is no longer in the library';
          } else if (active && !await platform.createModLink(source, link)) {
            failed[name] = 'Could not create its link in the game';
          } else if (!active && !await platform.removeModLink(link)) {
            failed[name] = 'Could not remove its link from the game';
          } else {
            switched.add(name);
          }
        }
        return (switched: switched, failed: failed, log: AppLog.recent());
      });

  Future<bool> renameMod(String oldName, String newName) async {
    final hashes = _hashes;
    try {
      if (modsPath == null) return false;

      final trimmed = newName.trim();
      if (trimmed.isEmpty || trimmed == oldName) return false;

      final oldModPath = path.join(modsPath!, oldName);
      final newModPath = path.join(modsPath!, trimmed);

      final oldDir = Directory(oldModPath);
      if (!await oldDir.exists()) return false;

      final newDir = Directory(newModPath);
      if (await newDir.exists()) return false;

      final wasActive = await isModActive(oldName);

      // Remove old symlink before renaming the folder
      if (wasActive && saveModsPath != null) {
        final oldLinkPath = path.join(saveModsPath!, oldName);
        await _platformService.removeModLink(oldLinkPath);
        await _configService.removeActiveMod(oldName);
        await _snapshotModPersistStates([oldName]);
      }

      await oldDir.rename(newModPath);
      hashes?.renameMod(oldName, trimmed);
      await _carryToNewName(oldName, trimmed);

      // Restore symlink under new name
      if (wasActive && saveModsPath != null) {
        final newLinkPath = path.join(saveModsPath!, trimmed);
        await _platformService.createModLink(newModPath, newLinkPath);
        await _configService.addActiveMod(trimmed);
        // The game files its values under the name, so it would start over.
        await _restoreModPersistState(trimmed);
        await _clearD3dxUserIniEntries(oldName);
      }

      // Migrate character tag
      final existingTag = _configService.modCharacterTags[oldName];
      if (existingTag != null) {
        await _configService.setModCharacterTag(trimmed, existingTag);
        await _configService.removeModCharacterTag(oldName);
      }

      // Migrate favorite
      final favorites = _configService.favoriteMods;
      if (favorites.contains(oldName)) {
        await _configService.removeFavoriteMod(oldName);
        await _configService.addFavoriteMod(trimmed);
      }

      return true;
    } catch (e) {
      AppLog.error('ModManagerService: renameMod error: $e');
      return false;
    }
  }

  /// Moves the cover, the saved ini values and the hidden flag of a mod that
  /// was renamed. None of them is worth failing the rename for.
  Future<void> _carryToNewName(String oldName, String newName) async {
    final game = _configService.currentGame;
    try {
      await _configService.renameModPersistState(oldName, newName);
      if (_configService.hiddenMods(game).contains(oldName)) {
        final _ = await _configService.setModHidden(game, oldName, false);
        final _ = await _configService.setModHidden(game, newName, true);
      }
      final covers = PathHelper.getModImagesPath(game: game);
      final cover = File(path.join(covers, '$oldName.png'));
      if (await cover.exists()) {
        final _ = await cover.rename(path.join(covers, '$newName.png'));
      }
    } catch (e) {
      AppLog.warn('Not everything of "$oldName" followed its rename: $e');
    }
  }

  Future<bool> deleteMod(String modId) async {
    final hashes = _hashes;
    try {
      if (modsPath == null) return false;

      if (await isModActive(modId)) {
        await deactivateMod(modId);
      }

      await _configService.removeFavoriteMod(modId);

      final modDir = Directory(path.join(modsPath!, modId));
      if (await modDir.exists()) {
        await modDir.delete(recursive: true);
      }
      await _configService.removeModCharacterTag(modId);
      hashes?.forgetMod(modId);

      return true;
    } catch (e) {
      AppLog.error('ModManagerService: deleteMod error: $e');
      return false;
    }
  }

  File? _d3dxUserIni() {
    if (saveModsPath == null) return null;
    return File(path.join(path.dirname(path.normalize(saveModsPath!)), 'd3dx_user.ini'));
  }

  Future<void> _snapshotModPersistStates(List<String> modNames) async {
    try {
      final file = _d3dxUserIni();
      if (file == null || !await file.exists()) return;

      const mods = r'$\mods\';
      final wanted = {for (final name in modNames) name.toLowerCase()};
      final states = <String, Map<String, String>>{};
      for (final line in await file.readAsLines()) {
        final t = line.trim();
        final eq = t.indexOf(' = ');
        final end = t.startsWith(mods) ? t.indexOf(r'\', mods.length) : -1;
        if (end < 0 || eq < end) continue;
        final name = t.substring(mods.length, end);
        if (!wanted.contains(name)) continue;
        (states[name] ??= {})[t.substring(0, eq)] = t.substring(eq + 3);
      }
      AppLog.debug('ModManagerService: snapshot of ${modNames.length} mods, ${states.length} with values');
      if (states.isNotEmpty) await _configService.saveModPersistStates(states);
    } catch (e) {
      AppLog.error('ModManagerService: _snapshotModPersistStates error: $e');
    }
  }

  Future<void> _restoreModPersistState(String modName) async {
    try {
      final saved = _configService.getModPersistState(modName);
      if (saved == null || saved.isEmpty) return;
      if (modsPath == null) return;

      final prefix = r'$\mods\' + modName.toLowerCase() + r'\';

      // Group saved entries by relative INI file path (lowercase keys from d3dx_user.ini)
      final byFile = <String, Map<String, String>>{};
      for (final entry in saved.entries) {
        if (!entry.key.startsWith(prefix)) continue;
        final remainder = entry.key.substring(prefix.length);
        final lastBackslash = remainder.lastIndexOf(r'\');
        if (lastBackslash < 0) continue;
        byFile.putIfAbsent(remainder.substring(0, lastBackslash), () => {})[remainder.substring(lastBackslash + 1)] = entry.value;
      }

      AppLog.debug('ModManagerService: restoring "$modName" across ${byFile.length} INI files');

      for (final fileEntry in byFile.entries) {
        final iniFile = await _findFileIgnoreCase(path.join(modsPath!, modName), fileEntry.key);
        if (iniFile == null) {
          AppLog.warn('ModManagerService: restore - not found: ${fileEntry.key}');
          continue;
        }

        final lines = await iniFile.readAsLines();
        bool modified = false;
        for (int i = 0; i < lines.length; i++) {
          final lower = lines[i].toLowerCase();
          if (!lower.contains('persist')) continue;
          for (final varEntry in fileEntry.value.entries) {
            if (lower.contains('\$${varEntry.key.toLowerCase()}')) {
              final eqIdx = lines[i].indexOf('=');
              if (eqIdx >= 0) {
                lines[i] = '${lines[i].substring(0, eqIdx + 1)} ${varEntry.value}';
                modified = true;
                break;
              }
            }
          }
        }

        if (modified) {
          await iniFile.writeAsString(lines.join('\n'));
          recordIniWrite(modName, iniFile.path);
          AppLog.debug('ModManagerService: updated defaults in ${iniFile.path}');
        }
      }

      // Clear d3dx_user.ini entries so INI defaults aren't overridden on reload
      await _clearD3dxUserIniEntries(modName);
    } catch (e) {
      AppLog.error('ModManagerService: _restoreModPersistState error: $e');
    }
  }

  Future<File?> _findFileIgnoreCase(String dirPath, String relPath) async {
    try {
      final parts = relPath.replaceAll(r'\', '/').split('/');
      String currentPath = dirPath;
      for (final part in parts) {
        final dir = Directory(currentPath);
        if (!await dir.exists()) return null;
        final entries = await dir.list().toList();
        FileSystemEntity? match;
        for (final entry in entries) {
          if (path.basename(entry.path).toLowerCase() == part.toLowerCase()) {
            match = entry;
            break;
          }
        }
        if (match == null) return null;
        currentPath = match.path;
      }
      final f = File(currentPath);
      return await f.exists() ? f : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _clearD3dxUserIniEntries(String modName) async {
    try {
      final file = _d3dxUserIni();
      if (file == null || !await file.exists()) return;
      final prefix = r'$\mods\' + modName.toLowerCase() + r'\';
      final lines = await file.readAsLines();
      final filtered = lines.where((l) => !l.trimLeft().startsWith(prefix)).toList();
      if (filtered.length != lines.length) {
        await file.writeAsString(filtered.join('\n'));
      }
    } catch (e) {
      AppLog.error('ModManagerService: _clearD3dxUserIniEntries error: $e');
    }
  }

  Future<void> _resetModPersistDefaults(String modName) async {
    try {
      if (modsPath != null) {
        final modDir = Directory(path.join(modsPath!, modName));
        if (await modDir.exists()) {
          await for (final entity in modDir.list(recursive: true)) {
            if (entity is! File || !entity.path.toLowerCase().endsWith('.ini')) continue;
            final lines = await entity.readAsLines();
            bool modified = false;
            for (int i = 0; i < lines.length; i++) {
              final lower = lines[i].toLowerCase();
              if (!lower.contains('persist') || !lines[i].contains('=')) continue;
              final eqIdx = lines[i].indexOf('=');
              if (lines[i].substring(eqIdx + 1).trim() != '0') {
                lines[i] = '${lines[i].substring(0, eqIdx + 1)} 0';
                modified = true;
              }
            }
            if (modified) {
              await entity.writeAsString(lines.join('\n'));
              recordIniWrite(modName, entity.path);
              AppLog.debug('ModManagerService: reset persist defaults in ${entity.path}');
            }
          }
        }
      }
      await _configService.clearModPersistState(modName);
      await _clearD3dxUserIniEntries(modName);
    } catch (e) {
      AppLog.error('ModManagerService: _resetModPersistDefaults error: $e');
    }
  }

  Future<bool> toggleMod(String modName) async {
    final isActive = await isModActive(modName);
    return isActive ? await deactivateMod(modName) : await activateMod(modName);
  }

  /// deletes the user-set image so the mod folder image applies again
  Future<bool> clearModImage(String modName) async {
    try {
      final override = File(
        path.join(
          PathHelper.getModImagesPath(game: _configService.currentGame),
          '$modName.png',
        ),
      );
      if (await override.exists()) {
        await override.delete();
        return true;
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  Future<bool> reloadMods() async {
    return await _platformService.sendF10ToGame();
  }

  Future<void> installF10Dependencies() async {
    await _platformService.checkDependencies();
  }

  Future<(List<String>, Map<String, String>)> importMods(List<String> folderPaths) async {
    // Read before the first await: a game switch while this copies must not
    // send the rest of the folders into the other game's library.
    final library = modsPath;
    final links = saveModsPath;
    final hashes = _hashes;
    if (folderPaths.isEmpty) return (<String>[], <String, String>{});

    try {
      final (valid, _) = await _validatePaths(library, links);
      if (!valid || library == null) return (<String>[], <String, String>{});

      final importedMods = <String>[];
      final autoTags = <String, String>{};
      final modsDir = Directory(library);

      if (!await modsDir.exists()) {
        await modsDir.create(recursive: true);
      }

      for (final folderPath in folderPaths) {
        final sourceDir = Directory(folderPath);
        if (!await sourceDir.exists()) continue;

        final modName = path.basename(folderPath);
        final targetPath = path.join(library, modName);
        final targetDir = Directory(targetPath);

        if (await targetDir.exists()) continue;

        try {
          await _copyDirectory(sourceDir, targetDir);
        } catch (e) {
          AppLog.error('ModManagerService: could not import $modName: $e');
          // Half a mod must not stay behind and pass for an installed one.
          if (await targetDir.exists()) await targetDir.delete(recursive: true);
          continue;
        }
        hashes?.recordMod(targetPath);
        importedMods.add(modName);

        final detectedChar = await _detectCharacterFromName(modName);
        if (detectedChar != null) {
          autoTags[modName] = detectedChar;
        }
      }

      return (importedMods, autoTags);
    } catch (e) {
      return (<String>[], <String, String>{});
    }
  }

  String _normalizeModName(String name) {
    // Insert space before an uppercase letter that follows a lowercase letter (CamelCase split)
    final camelExpanded = name.replaceAllMapped(
      RegExp(r'([a-z])([A-Z])'),
      (m) => '${m[1]} ${m[2]}',
    );
    return camelExpanded
        .replaceAll(RegExp(r'[_\-\.\s]+'), ' ')
        .toLowerCase()
        .trim();
  }

  /// Names a mod's folder, ini or subfolder can carry for each agent.
  ///
  /// One table for both passes: it drifted apart once already, which left
  /// the ini scan tagging for a roster eighteen agents out of date.
  static const Map<String, List<String>> _zzzAliases = {
    'alice': ['alice', 'alice thymefield'],
    'anby': ['anby', 'anby demara'],
    'anton': ['anton', 'anton ivanov'],
    'aria': ['aria'],
    'astra': ['astra', 'astrayao', 'astra yao'],
    'banyue': ['banyue'],
    'belle': ['belle'],
    'ben': ['ben', 'ben bigger'],
    // NOTE: must precede 'billy' so "starlight billy" mods aren't tagged as billy
    'starlightbilly': ['starlightbilly', 'starlight billy', 'starlight-billy'],
    'billy': ['billy', 'billyherinkton', 'billy kid'],
    'burnice': ['burnice', 'burnice white'],
    'caesar': ['caesar', 'caesar king'],
    'cissia': ['cissia'],
    'claret': ['claret', 'claret flint'],
    'corin': ['corin', 'corin wickes'],
    'dialyn': ['dialyn'],
    'ellen': ['ellen', 'ellen joe'],
    'evelyn': ['evelyn', 'evelyn chevalier'],
    'grace': ['grace', 'grace howard'],
    'harumasa': ['harumasa', 'asaba harumasa'],
    'hugo': ['hugo', 'hugo vlad'],
    'jane': ['jane', 'janedoe', 'jane doe'],
    'jufufu': ['jufufu', 'ju fufu'],
    'koleda': ['koleda', 'koleda belobog'],
    'lighter': ['lighter', 'lighter lorenz'],
    'lucia': ['lucia', 'lucia elowen'],
    'lucy': ['lucy', 'lucy kushinada'],
    'lycaon': ['lycaon', 'von lycaon', 'vonlycaon'],
    'manato': ['manato', 'komano manato'],
    'miyabi': ['miyabi', 'hoshimi miyabi'],
    'nangongyu': ['nangongyu', 'nangong yu'],
    'nekomata': ['nekomata', 'nekomiya mana'],
    'nicole': ['nicole', 'nicole demara'],
    'norma': ['norma', 'norma hollowell'],
    'orphie': ['orphie', 'orphiemagus', 'orphie magus', 'orphie magnusson'],
    'panyinhu': ['panyinhu', 'pan yinhu'],
    'phoenix': ['phoenix', 'phoenix reffaella', 'reffaella'],
    'piper': ['piper', 'piper wheel'],
    'promeia': ['promeia'],
    'pulchra': ['pulchra', 'pulchra fellini'],
    'pyrois': ['pyrois'],
    'quinqiy': ['quinqiy', 'qingyi'],
    'remielle': ['remielle', 'remielle dan'],
    'rina': ['rina', 'alexandrina', 'alexandrina sebastiane'],
    'roxy': ['roxy', 'roxy ifrita', 'roxy ifrita pryce'],
    'seed': ['seed'],
    'seth': ['seth', 'seth lowell'],
    'severian': ['severian', 'severian lowell'],
    'sigrid': ['sigrid'],
    'solder0anby': ['solder0anby', 'soldier 0', 'soldier0'],
    'solder11': ['solder11', 'soldier 11', 'soldier11'],
    'soukaku': ['soukaku'],
    'sunna': ['sunna'],
    'trigger': ['trigger'],
    'velina': ['velina', 'velina airgid'],
    'vivian': ['vivian', 'vivian banshee'],
    'wise': ['wise'],
    'yanagi': ['yanagi', 'tsukishiro yanagi'],
    'yeshunguang': ['yeshunguang', 'ye shunguang', 'shunguang'],
    'yidhari': ['yidhari', 'yidhari murphy'],
    'yixuan': ['yixuan'],
    'yuzuha': ['yuzuha', 'ukinami yuzuha'],
    'zhao': ['zhao'],
    'zhuyuan': ['zhuyuan', 'zhu yuan'],
  };

  /// Same as [_zzzAliases], for Wuthering Waves.
  static const Map<String, List<String>> _wwAliases = {
    'aalto': ['aalto'],
    'baizhi': ['baizhi'],
    'brant': ['brant'],
    'calcharo': ['calcharo'],
    'camellya': ['camellya'],
    'cantarella': ['cantarella'],
    'carlotta': ['carlotta'],
    'changli': ['changli'],
    'chixia': ['chixia'],
    'ciaccona': ['ciaccona'],
    'danjin': ['danjin'],
    'encore': ['encore'],
    'jianxin': ['jianxin'],
    'jiyan': ['jiyan'],
    'jinhsi': ['jinhsi'],
    'lingyang': ['lingyang'],
    'lumi': ['lumi'],
    'mortefi': ['mortefi'],
    'phoebe': ['phoebe'],
    'roccia': ['roccia'],
    'rover_spectro': ['rover spectro', 'roverspectro', 'spectro rover'],
    'rover_havoc': ['rover havoc', 'roverhavoc', 'havoc rover'],
    'sanhua': ['sanhua'],
    'shorekeeper': ['shorekeeper'],
    'taoqi': ['taoqi'],
    'verina': ['verina'],
    'xiangliyao': ['xiangliyao', 'xiangli yao'],
    'yinlin': ['yinlin'],
    'youhu': ['youhu'],
    'yuanwu': ['yuanwu'],
    'zani': ['zani'],
    'zhezhi': ['zhezhi'],
  };

  /// Every alias as a whole-word match, compiled once, in table order, each
  /// tagged with the game whose roster it belongs to: "starlight billy"
  /// before "billy".
  static final List<(String, String, String, RegExp)> _aliasPatterns = [
    for (final (game, table) in [
      ('zzz', _zzzAliases),
      ('ww', _wwAliases),
      ('endfield', endfieldCharacterAliases),
    ])
      for (final entry in table.entries)
        for (final alias in entry.value)
          (
            game,
            entry.key,
            alias,
            RegExp(r'\b' + RegExp.escape(alias) + r'\b', caseSensitive: false),
          ),
  ];

  Future<String?> _detectCharacterFromName(String modName) async {
    final fromFiles = await _detectCharacterFromFiles(modName);
    if (fromFiles != null) return fromFiles;

    final match = _matchAlias(_normalizeModName(modName));
    if (match == null) {
      AppLog.debug('ModManager: no character detected for "$modName"');
      return null;
    }
    final (charId, alias) = match;
    AppLog.debug('ModManager: detected "$charId" (alias: "$alias") in "$modName"');
    return charId;
  }

  /// Looks inside the mod's folder: its ini files first, then the names of
  /// its direct subfolders.
  Future<String?> _detectCharacterFromFiles(String modName) async {
    final modsPath = _configService.modsPath;
    if (modsPath == null || modsPath.isEmpty) return null;

    final modDir = Directory(path.join(modsPath, modName));
    try {
      if (!await modDir.exists()) return null;
      return await _characterFromIniFiles(modDir, modName) ??
          await _characterFromSubdirs(modDir, modName);
    } catch (e) {
      AppLog.error('ModManager: error scanning mod files for "$modName": $e');
      return null;
    }
  }

  Future<String?> _characterFromIniFiles(Directory modDir, String modName) async {
    await for (final entity in modDir.list(recursive: true)) {
      if (entity is! File) continue;
      if (path.extension(entity.path).toLowerCase() != '.ini') continue;

      final String content;
      try {
        content = await entity.readAsString();
      } catch (e) {
        continue; // unreadable or not text
      }
      final charId = _findCharacterInText(content);
      if (charId != null) {
        AppLog.debug('ModManager: detected "$charId" from INI ${path.basename(entity.path)} in "$modName"');
        return charId;
      }
    }
    return null;
  }

  Future<String?> _characterFromSubdirs(Directory modDir, String modName) async {
    await for (final entity in modDir.list(recursive: false)) {
      if (entity is! Directory) continue;

      final subdirName = _normalizeModName(path.basename(entity.path));
      final charId = _findCharacterInText(subdirName);
      if (charId != null) {
        AppLog.debug('ModManager: detected "$charId" from subdir "$subdirName" in "$modName"');
        return charId;
      }
    }
    return null;
  }

  /// The current game's first alias found in [text] as (character id,
  /// alias), or null. Another game's names never match: an Endfield "Yvonne"
  /// skin is no ZZZ agent.
  (String, String)? _matchAlias(String text) {
    if (text.isEmpty) return null;
    final game = _configService.currentGame;
    if (game.isEmpty) return null;

    for (final (table, charId, alias, pattern) in _aliasPatterns) {
      if (table != game) continue;
      if (pattern.hasMatch(text)) return (charId, alias);
    }
    return null;
  }

  String? _findCharacterInText(String text) => _matchAlias(text)?.$1;

  Future<Map<String, String>> autoTagAllMods() async {
    try {
      final modNames = await scanMods();
      final autoTags = <String, String>{};

      for (final modName in modNames) {
        final existingTag = _configService.modCharacterTags[modName];
        if (existingTag != null && existingTag != 'unknown') continue;

        final detectedChar = await _detectCharacterFromName(modName);
        if (detectedChar != null) {
          await _configService.setModCharacterTag(modName, detectedChar);
          autoTags[modName] = detectedChar;
        }
      }

      return autoTags;
    } catch (e) {
      return {};
    }
  }

  /// Copies [source] into [destination]. The listing reports a symlink that
  /// loops back up as a link instead of descending into it again.
  Future<void> _copyDirectory(Directory source, Directory destination) async {
    if (!await source.exists()) {
      throw FileSystemException('source folder is gone', source.path);
    }
    // Would keep listing its own fresh copies.
    if (path.isWithin(source.path, destination.path)) {
      throw FileSystemException('destination is inside source', destination.path);
    }
    await destination.create(recursive: true);

    await for (final entity in source.list(recursive: true)) {
      final target = path.join(
        destination.path,
        path.relative(entity.path, from: source.path),
      );
      if (entity is Directory) {
        await Directory(target).create(recursive: true);
      } else if (entity is File) {
        await Directory(path.dirname(target)).create(recursive: true);
        await entity.copy(target);
      }
    }
  }

  Future<CharacterKeybinds?> getCharacterKeybinds(String characterId) async {
    try {
      if (modsPath == null) return null;
      final characterPath = path.join(modsPath!, characterId);
      if (!await Directory(characterPath).exists()) return null;
      return await _iniParser.parseCharacterDirectory(characterId, characterPath);
    } catch (e) {
      AppLog.error('ModManagerService: getCharacterKeybinds error for $characterId: $e');
      return null;
    }
  }

  Future<Map<String, CharacterKeybinds>> getAllCharactersKeybinds() async {
    try {
      if (modsPath == null) return {};
      return await _iniParser.parseAllCharacters(modsPath!);
    } catch (e) {
      AppLog.error('ModManagerService: getAllCharactersKeybinds error: $e');
      return {};
    }
  }

  Future<List<CharacterInfo>> enrichCharactersWithKeybinds(
    List<CharacterInfo> characters,
  ) async {
    final library = modsPath;
    if (library == null || library.isEmpty) return characters;

    try {
      final scan = await IniParserService.scanFolders({
        for (final character in characters)
          for (final mod in character.skins) path.join(library, mod.id),
      });
      for (final problem in scan.problems) {
        AppLog.write(problem.level, problem.message, details: problem.details);
      }

      return [
        for (final character in characters)
          character.copyWith(
            skins: [
              for (final mod in character.skins)
                mod.copyWith(keybinds: scan.keybinds[path.join(library, mod.id)]),
            ],
          ),
      ];
    } catch (e) {
      AppLog.error('ModManagerService: enrichCharactersWithKeybinds error: $e');
      return characters;
    }
  }
}
