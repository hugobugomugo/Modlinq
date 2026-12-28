import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/game_type.dart';
import '../../models/nte_mod.dart';
import '../../services/app_log.dart';
import '../../services/config_service.dart';
import '../../services/game_process_watch.dart';
import '../../services/nte_mod_installer.dart';
import '../../services/nte_mod_library.dart';
import '../../services/nte_mods_adapter.dart';
import '../../utils/path_helper.dart';
import 'silver_palace_detection.dart';

/// Silver Palace pak mods: copied into `Content/Paks/ModlinqMods/<mod>`, which
/// the Everlight loader mounts. Native code (dll, asi, exe) is refused at
/// import and again at enable, because the game ships AntiCheatExpert.
///
/// Like NTE, the game folder is derived state: a mod is enabled when its
/// files are there, and the stored intent only says what to put back.
class SilverPalaceModManager implements FileModManager {
  static const String _key = 'sp';

  static const Set<String> payloadExtensions = {'pak'};
  static const Set<String> refusedExtensions = {'dll', 'asi', 'exe'};

  /// What import accepts: refused files are let in so the mod can be judged
  /// whole and turned away with the anti-cheat reason, then deleted again.
  static const Set<String> _importable = {'pak', 'dll', 'asi', 'exe'};

  static const int _maxMods = 4096;
  static const int _maxFilesPerMod = 4096;

  static const String dllRefusal =
      'DLL mods are not supported for Silver Palace: the game ships AntiCheatExpert';
  static const String notPakMod = 'not a pak mod';

  @override
  final NteModLibrary library;
  final NteModInstaller installer;
  final ConfigService config;
  final GameProcessWatch processes;

  SilverPalaceModManager({
    required this.library,
    required this.installer,
    required this.config,
    GameProcessWatch? processes,
  }) : processes = processes ?? GameProcessWatch();

  /// Null until a folder that holds the game is configured. A folder that
  /// went away (unmounted drive, uninstalled game) also gives null, so
  /// nothing ever creates `ModlinqMods` in a place the game is not.
  static SilverPalaceModManager? fromConfig(
    ConfigService config, {
    GameProcessWatch? processes,
  }) {
    final gamePath = config.gamePathOf(_key);
    if (gamePath == null || gamePath.isEmpty) return null;

    final install = SilverPalaceDetection.validate(gamePath);
    if (!install.valid) return null;

    return SilverPalaceModManager(
      library: NteModLibrary(
        resolveLibraryPath(config),
        payloadExtensions: _importable,
        hashes: config.libraryHashes?.forGame(_key),
      ),
      installer: NteModInstaller.forPaths(
        gameRoot: install.path,
        pakTarget: install.pakModsPath,
        asiTarget: install.binariesPath,
      ),
      config: config,
      processes: processes,
    );
  }

  static String resolveLibraryPath(ConfigService config) {
    final configured = config.libraryPathOf(_key);
    if (configured != null && configured.isNotEmpty) return configured;

    final appData = PathHelper.getAppDataPath();
    if (appData.isEmpty) throw StateError('app data folder is unknown');
    return p.join(appData, 'silver_palace_mods');
  }

  /// Why [mod] may not go into the game, or null when it may.
  static String? refusalOf(NteMod mod) {
    if (mod.name.isEmpty) throw ArgumentError.value(mod.name, 'mod.name');

    for (final file in mod.files) {
      final extension = p.extension(file).toLowerCase().replaceFirst('.', '');
      if (refusedExtensions.contains(extension)) return dllRefusal;
    }
    return mod.isPak ? null : notPakMod;
  }

  @override
  GameType get gameType => GameType.silverPalace;

  @override
  List<NteMod> listMods() {
    final categories = config.modCategoriesOf(_key);

    return library
        .listMods()
        .map(
          (mod) => mod.copyWith(
            category: categories[mod.name],
            enabled: installer.isEnabled(mod),
          ),
        )
        .toList();
  }

  @override
  Future<NteApplyResult> setEnabled(String modName, bool enabled) =>
      setAllEnabled([modName], enabled);

  @override
  Future<NteApplyResult> setAllEnabled(List<String> modNames, bool enabled) async {
    final errors = <String, String>{};
    final mods = <NteMod>[];
    for (final name in modNames) {
      _checkName(name);
      final mod = _resolve(name);
      final refusal = enabled && mod != null ? refusalOf(mod) : null;
      if (mod == null) {
        errors[name] = 'Mod is no longer in the library';
      } else if (refusal != null) {
        errors[name] = refusal;
      } else {
        mods.add(mod);
      }
    }
    if (mods.isEmpty) return NteApplyResult(errors: errors);

    final names = {for (final mod in mods) mod.name};
    final intent = config.enabledModsOf(_key).toSet();
    enabled ? intent.addAll(names) : intent.removeAll(names);
    if (!await config.setEnabledModsOf(_key, intent.toList())) {
      return NteApplyResult(
        errors: {
          ...errors,
          for (final name in names) name: 'Could not save the change',
        },
      );
    }

    final result = await installer.applyInBackground(
      mods,
      enabled ? names : const {},
    );
    return result.withErrors(errors);
  }

  /// Puts back every mod that should be on but is not, such as after a game
  /// update wiped `ModlinqMods`. Never uninstalls: mods already in the game folder
  /// are adopted into the intent instead.
  @override
  Future<NteApplyResult> syncWithIntent() async {
    // False only means "try again on the next load": the sync goes on.
    final _ = await migrateModsFolder();

    final mods = listMods();
    final installed = mods.where((mod) => mod.enabled).map((mod) => mod.name);
    final intent = config.enabledModsOf(_key).toSet();

    final adopted = {...intent, ...installed};
    if (adopted.length != intent.length &&
        !await config.setEnabledModsOf(_key, adopted.toList())) {
      AppLog.warn('Could not save the adopted Silver Palace mods');
    }

    final missing = mods
        .where((mod) => adopted.contains(mod.name) && !mod.enabled)
        .where((mod) => refusalOf(mod) == null)
        .toList();
    if (missing.isEmpty) return const NteApplyResult();

    final applied = installer.apply(missing, adopted);
    final changed = applied.applied.isNotEmpty || applied.hasFailures;
    final running = changed &&
        await processes.isRunning(SilverPalaceDetection.shippingExe);

    return applied.copyWith(gameRunning: running);
  }

  String get _legacyPakPath =>
      p.join(p.dirname(installer.pakTarget), '~mods');

  /// Moves Modlinq's copies from `~mods` to `ModlinqMods`, once. True when
  /// the move is done, now or earlier. False leaves the flag unset so the
  /// next load retries; every step is safe to repeat.
  Future<bool> migrateModsFolder() async {
    if (config.spModsFolderMigrated) return true;
    if (await processes.isRunning(SilverPalaceDetection.shippingExe)) {
      AppLog.info('Silver Palace is running: mods folder migration postponed');
      return false;
    }

    final legacy = _legacyInstaller();
    final categories = config.modCategoriesOf(_key);
    final all = library.listMods();
    if (all.length > _maxMods) {
      throw StateError('library holds ${all.length} mods, limit is $_maxMods');
    }
    final moveSet = [
      for (final mod in all)
        if (refusalOf(mod) == null)
          if (legacy.isEnabled(mod.copyWith(category: categories[mod.name])))
            mod.copyWith(category: categories[mod.name]),
    ];

    final blocked = _blockedTarget(moveSet);
    if (blocked != null) {
      AppLog.warn('Silver Palace mods folder migration blocked', details: blocked);
      return false;
    }

    final copied = <NteMod>[];
    for (final mod in moveSet) {
      try {
        installer.enable(mod);
        copied.add(mod);
      } catch (e) {
        _rollBack(copied);
        AppLog.warn('Silver Palace mods folder migration failed', details: '$e');
        return false;
      }
    }

    final stuck = removeLegacyCopies(moveSet);
    if (stuck.isNotEmpty) {
      AppLog.warn(
        'Could not clear ~mods of ${stuck.join(', ')}; will retry next load',
      );
      return false;
    }
    return config.setSpModsFolderMigrated();
  }

  /// Removes each of [mods]' own files from `~mods`, then the category
  /// folders that this left empty and `~mods` itself when it is empty.
  /// Hand-placed files keep their folders. Returns the names that could not
  /// be cleaned.
  List<String> removeLegacyCopies(Iterable<NteMod> mods) {
    final list = mods.toList();
    if (list.length > _maxMods) {
      throw StateError('${list.length} mods, limit is $_maxMods');
    }
    final legacy = _legacyInstaller();
    final failed = <String>[];

    for (final mod in list) {
      if (refusalOf(mod) != null) continue;
      try {
        legacy.disable(mod);
      } catch (e) {
        AppLog.warn('Could not remove ~mods copy of ${mod.name}', details: '$e');
        failed.add(mod.name);
      }
    }

    _deleteEmptyFolders();
    return failed;
  }

  NteModInstaller _legacyInstaller() => NteModInstaller.forPaths(
    gameRoot: installer.gameRoot,
    pakTarget: _legacyPakPath,
    asiTarget: _legacyPakPath,
  );

  /// A reason the copy into the new folder cannot work, or null. Nothing is
  /// touched until every target passes.
  String? _blockedTarget(List<NteMod> moveSet) {
    final root = installer.pakTarget;
    for (final mod in moveSet) {
      if (mod.files.length > _maxFilesPerMod) {
        throw StateError('${mod.name} has ${mod.files.length} files');
      }
      final category = mod.category;
      final base = category == null || category.isEmpty
          ? p.join(root, mod.name)
          : p.join(root, category, mod.name);

      for (final file in mod.files) {
        final target = p.join(base, p.relative(file, from: mod.dirPath));
        if (!File(file).existsSync()) return '${mod.name}: $file is missing';
        if (FileSystemEntity.isDirectorySync(target)) {
          return '${mod.name}: $target is a folder';
        }
      }
    }
    return null;
  }

  void _rollBack(List<NteMod> copied) {
    for (final mod in copied) {
      try {
        installer.disable(mod);
      } catch (e) {
        AppLog.warn('Could not undo the copy of ${mod.name}', details: '$e');
      }
    }
  }

  /// Deletes empty category folders in `~mods`, then `~mods` if it is empty.
  void _deleteEmptyFolders() {
    final root = Directory(_legacyPakPath);
    if (!root.existsSync()) return;

    try {
      final folders = root.listSync().whereType<Directory>().take(_maxMods);
      for (final folder in folders) {
        if (folder.listSync().isEmpty) folder.deleteSync();
      }
      if (root.listSync().isEmpty) root.deleteSync();
    } on FileSystemException catch (e) {
      AppLog.warn('Could not tidy ~mods', details: '$e');
    }
  }

  /// Files a mod under [category], which is also its subfolder in `ModlinqMods`,
  /// and moves an installed copy there.
  @override
  Future<NteApplyResult> setCategory(String modName, String? category) =>
      setAllCategories([modName], category);

  @override
  Future<NteApplyResult> setAllCategories(
    List<String> modNames,
    String? category,
  ) async {
    for (final name in modNames) {
      _checkName(name);
    }
    // The category is a folder below ModlinqMods: a separator would nest it
    // deeper than the installer looks, and the copy could never be removed.
    if (category != null && category.isNotEmpty) _checkName(category);
    if (!await config.setModGroups(_key, modNames, category)) {
      return NteApplyResult(
        errors: {for (final name in modNames) name: 'Could not save the change'},
      );
    }

    final installed = [
      for (final name in modNames)
        if (_resolve(name) case final mod? when installer.isEnabled(mod)) mod,
    ];
    return installer.applyInBackground(installed, {
      for (final mod in installed) mod.name,
    }, reinstall: true);
  }

  /// Renames a mod and carries its category, enabled state and favourite
  /// flag over. The installed copy is keyed by name, so it is removed first
  /// and put back under the new one.
  @override
  Future<NteMod> rename(String oldName, String newName) async {
    _checkName(oldName);
    final existing = _resolve(oldName);
    if (existing == null) {
      throw StateError('Mod "$oldName" is not in the library');
    }

    final wasEnabled = installer.isEnabled(existing);
    if (wasEnabled) installer.disable(existing);

    final renamed = library.renameMod(oldName, newName);
    final category = existing.category;
    if (category != null) {
      _logIfUnsaved(await config.setModCategoryOf(_key, oldName, null), oldName);
      _logIfUnsaved(
        await config.setModCategoryOf(_key, renamed.name, category),
        renamed.name,
      );
    }

    final intent = config.enabledModsOf(_key).toSet();
    if (intent.remove(oldName)) {
      final _ = intent.add(renamed.name);
    }
    _logIfUnsaved(await config.setEnabledModsOf(_key, intent.toList()), renamed.name);

    final favorites = config.favoriteModsOf(_key).toSet();
    if (favorites.remove(oldName)) {
      final _ = favorites.add(renamed.name);
    }
    _logIfUnsaved(
      await config.setFavoriteModsOf(_key, favorites.toList()),
      renamed.name,
    );

    final withCategory = renamed.copyWith(category: category);
    if (wasEnabled) installer.enable(withCategory);
    return withCategory.copyWith(enabled: wasEnabled);
  }

  @override
  bool isFavorite(String modName) {
    _checkName(modName);
    return config.favoriteModsOf(_key).contains(modName);
  }

  @override
  Future<void> toggleFavorite(String modName) async {
    _checkName(modName);
    final favorites = config.favoriteModsOf(_key).toSet();
    final _ = favorites.contains(modName)
        ? favorites.remove(modName)
        : favorites.add(modName);
    _logIfUnsaved(await config.setFavoriteModsOf(_key, favorites.toList()), modName);
  }

  @override
  String setPreviewImage(String modName, List<int> bytes, {String extension = 'png'}) {
    _checkName(modName);
    if (bytes.isEmpty) throw ArgumentError.value(bytes, 'bytes', 'must not be empty');
    return library.setPreviewImage(modName, bytes, extension: extension);
  }

  @override
  String? previewImageFor(String modName) {
    _checkName(modName);
    return library.previewImageFor(modName);
  }

  @override
  bool clearPreviewImage(String modName) {
    _checkName(modName);
    return library.clearPreviewImage(modName);
  }

  /// Imports folders and archives. A source with native code is imported,
  /// checked, and deleted again, so archives and folders are judged alike.
  @override
  Future<List<NteMod>> import(
    List<String> paths, {
    required Map<String, String> skipped,
    String? nameOverride,
  }) async {
    final imported = <NteMod>[];
    final name = paths.length == 1 ? nameOverride : null;

    for (final path in paths) {
      final source = p.basename(path);
      try {
        final mod = await _importOne(path, name);
        if (mod == null) {
          skipped[source] = FileSystemEntity.isDirectorySync(path) ||
                  NteModLibrary.isSupportedArchive(path)
              ? notPakMod
              : 'Unsupported file type';
          continue;
        }

        final refusal = refusalOf(mod);
        if (refusal == null) {
          imported.add(mod);
        } else {
          library.deleteMod(mod.name);
          skipped[source] = refusal;
        }
      } catch (e) {
        skipped[source] = e is StateError ? e.message : e.toString();
      }
    }
    return imported;
  }

  Future<NteMod?> _importOne(String path, String? name) async {
    if (path.isEmpty) throw ArgumentError.value(path, 'path', 'must not be empty');

    if (FileSystemEntity.isDirectorySync(path)) {
      return library.importDirectory(path, nameOverride: name);
    }
    if (NteModLibrary.isSupportedArchive(path)) {
      return library.importArchive(path, nameOverride: name);
    }
    return null;
  }

  /// Removes a mod from the game folder, the library and the settings.
  @override
  Future<void> delete(String modName) async {
    _checkName(modName);
    final mod = _resolve(modName);
    if (mod != null) {
      try {
        installer.disable(mod);
      } catch (e) {
        // The library copy goes regardless; a locked game file is cleaned
        // up by the next sync once the game lets go of it.
        AppLog.warn('Could not remove installed copy of $modName', details: '$e');
      }
    }

    library.deleteMod(modName);
    _logIfUnsaved(await config.setModCategoryOf(_key, modName, null), modName);

    final intent = config.enabledModsOf(_key);
    if (intent.remove(modName)) {
      _logIfUnsaved(await config.setEnabledModsOf(_key, intent), modName);
    }

    final favorites = config.favoriteModsOf(_key);
    if (favorites.remove(modName)) {
      _logIfUnsaved(await config.setFavoriteModsOf(_key, favorites), modName);
    }
  }

  NteMod? _resolve(String modName) {
    final mod = library.findMod(modName);
    return mod?.copyWith(category: config.modCategoriesOf(_key)[modName]);
  }

  static void _checkName(String modName) {
    if (modName.isEmpty) {
      throw ArgumentError.value(modName, 'modName', 'must not be empty');
    }
    if (modName.contains(RegExp(r'[/\\]'))) {
      throw ArgumentError.value(modName, 'modName', 'must not contain a path separator');
    }
  }

  static void _logIfUnsaved(bool saved, String modName) {
    if (!saved) AppLog.warn('Could not save Silver Palace settings for $modName');
  }
}
