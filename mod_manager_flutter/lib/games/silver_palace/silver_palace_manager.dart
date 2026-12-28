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

/// Silver Palace pak mods: copied into `Content/Paks/~mods/<mod>`, with no
/// loader and nothing patched. Native code (dll, asi, exe) is refused at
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
  /// nothing ever creates `~mods` in a place the game is not.
  static SilverPalaceModManager? fromConfig(ConfigService config) {
    final gamePath = config.gamePathOf(_key);
    if (gamePath == null || gamePath.isEmpty) return null;

    final install = SilverPalaceDetection.validate(gamePath);
    if (!install.valid) return null;

    return SilverPalaceModManager(
      library: NteModLibrary(
        resolveLibraryPath(config),
        payloadExtensions: _importable,
      ),
      installer: NteModInstaller.forPaths(
        gameRoot: install.path,
        pakTarget: install.pakModsPath,
        asiTarget: install.binariesPath,
      ),
      config: config,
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
  /// update wiped `~mods`. Never uninstalls: mods already in the game folder
  /// are adopted into the intent instead.
  @override
  Future<NteApplyResult> syncWithIntent() async {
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

  /// Files a mod under [category], which is also its subfolder in `~mods`,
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
    // The category is a folder below ~mods: a separator would nest it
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
