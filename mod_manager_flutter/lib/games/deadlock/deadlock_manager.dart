import 'package:path/path.dart' as p;

import 'dart:io';
import 'dart:isolate';

import '../../models/game_type.dart';
import '../../models/nte_mod.dart';
import '../../services/app_log.dart';
import '../../services/config_service.dart';
import '../../services/nte_mod_installer.dart';
import '../../services/nte_mod_library.dart';
import '../../services/nte_mods_adapter.dart';
import '../../utils/path_helper.dart';
import 'deadlock_gameinfo.dart';
import 'deadlock_installer.dart';

/// Slot store backed by the app config, so load order survives a restart.
class ConfigSlotStore implements DeadlockSlotStore {
  final ConfigService config;

  ConfigSlotStore(this.config);

  @override
  Map<String, int> get slots => config.deadlockSlots;

  @override
  Future<void> save(Map<String, int> value) async {
    if (!await config.setDeadlockSlots(value)) {
      throw StateError('Could not save the change');
    }
  }
}

/// Ties the Deadlock library, the game folder and the config together.
///
/// Mirrors [NteModManager]: the game folder is derived state, the library is
/// the source of truth, and nothing the user imported is ever deleted by
/// toggling a mod off.
class DeadlockModManager implements FileModManager {
  @override
  final NteModLibrary library;
  final DeadlockModInstaller installer;
  final DeadlockGameinfo gameinfo;
  final ConfigService config;

  DeadlockModManager({
    required this.library,
    required this.installer,
    required this.gameinfo,
    required this.config,
  });

  /// Source 2 archives. The rest of the library machinery - importing,
  /// previews, renaming - is shared with the other games.
  static const Set<String> payloadExtensions = {'vpk'};

  static DeadlockModManager? fromConfig(ConfigService config) {
    final gamePath = config.deadlockGamePath;
    if (gamePath == null || gamePath.isEmpty) return null;

    return DeadlockModManager(
      library: NteModLibrary(
        resolveLibraryPath(config),
        payloadExtensions: payloadExtensions,
        hashes: config.libraryHashes?.forGame('deadlock'),
      ),
      installer: DeadlockModInstaller(
        gameRoot: gamePath,
        slots: ConfigSlotStore(config),
      ),
      gameinfo: DeadlockGameinfo(gamePath),
      config: config,
    );
  }

  /// Imported mods live in the app data folder so they survive a game
  /// reinstall, same as the NTE library.
  static String resolveLibraryPath(ConfigService config) {
    final configured = config.deadlockLibraryPath;
    if (configured != null && configured.isNotEmpty) return configured;

    return p.join(PathHelper.getAppDataPath(), 'deadlock_mods');
  }

  @override
  GameType get gameType => GameType.deadlock;

  /// All library mods, with their category and live installed state.
  @override
  List<NteMod> listMods() {
    final categories = config.deadlockModCategories;

    return library
        .listMods()
        .map(
          (mod) => mod.copyWith(
            category: categories[mod.name],
            enabled: installer.isEnabled(mod.name),
          ),
        )
        .toList();
  }

  /// Installs mods that should be on but are not — a locked file, or a game
  /// folder wiped by an update. Never uninstalls, same rule as NTE.
  @override
  Future<NteApplyResult> syncWithIntent() async {
    // No gameinfo.gi means the game moved or was uninstalled, not patched.
    // Reinstalling would rebuild a ghost game tree the client never reads.
    if (!gameinfo.exists) {
      return NteApplyResult(
        errors: {
          'Deadlock': 'Deadlock not found at ${gameinfo.gameRoot}. If the game moved, '
              'set its folder in Settings',
        },
      );
    }

    // Checked first and unconditionally: a Deadlock patch ships a fresh
    // gameinfo.gi without the addons path, which leaves every vpk in place and
    // none of them loading.
    final repaired = await repairGameinfo();

    final missing = listMods()
        .where((mod) => installer.slotOf(mod.name) != null && !mod.enabled)
        .toList();
    if (missing.isEmpty) return NteApplyResult(loaderRepaired: repaired);

    final applied = <String>[];
    final errors = <String, String>{};

    for (final mod in missing) {
      try {
        await installer.enable(mod.name, mod.dirPath);
        applied.add(mod.name);
      } catch (e) {
        errors[mod.name] = '$e';
      }
    }

    return NteApplyResult(
      applied: applied,
      errors: errors,
      loaderRepaired: repaired,
    );
  }

  /// Copies folders and archives into the library.
  @override
  Future<List<NteMod>> import(
    List<String> paths, {
    required Map<String, String> skipped,
    String? nameOverride,
  }) async {
    final imported = <NteMod>[];
    final name = paths.length == 1 ? nameOverride : null;

    for (final path in paths) {
      try {
        final NteMod? mod;

        if (FileSystemEntity.isDirectorySync(path)) {
          mod = library.importDirectory(path, nameOverride: name);
        } else if (NteModLibrary.isSupportedArchive(path)) {
          mod = await library.importArchive(path, nameOverride: name);
        } else {
          skipped[p.basename(path)] = 'Unsupported file type';
          continue;
        }

        if (mod == null) {
          skipped[p.basename(path)] = 'No .vpk files found';
        } else {
          imported.add(mod);
        }
      } catch (e) {
        skipped[p.basename(path)] = e is StateError ? e.message : e.toString();
      }
    }

    return imported;
  }

  List<String> listCategories() {
    final categories = config.deadlockModCategories.values.toSet().toList();
    categories.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return categories;
  }

  /// Which `pakNN` slot a mod occupies, which is also its load order.
  int? slotOf(String modName) => installer.slotOf(modName);

  /// Turns a mod on or off.
  ///
  /// Enabling patches `gameinfo.gi` first: without that entry Source 2 never
  /// reads the addons folder, so the copy would look successful and change
  /// nothing in game.
  @override
  Future<NteApplyResult> setEnabled(String modName, bool enabled) =>
      setAllEnabled([modName], enabled);

  @override
  Future<NteApplyResult> setAllEnabled(List<String> modNames, bool enabled) async {
    final errors = <String, String>{};
    final folders = <String, String>{};
    for (final name in modNames) {
      final mod = enabled ? library.findMod(name) : null;
      if (enabled && mod == null) {
        errors[name] = 'Mod is no longer in the library';
      } else {
        folders[name] = mod?.dirPath ?? '';
      }
    }
    if (folders.isEmpty) return NteApplyResult(errors: errors);

    try {
      if (enabled) {
        // Without the addons search path the copy succeeds and the game still
        // loads nothing, so the patch comes first.
        gameinfo.ensurePatched();
        await installer.reserve(folders.keys);
      }
      final (result, freed) = await _switchFiles(
        installer.gameRoot,
        installer.slots.slots,
        folders,
        enabled,
      );
      if (freed.isNotEmpty) {
        await installer.slots.save(
          Map.of(installer.slots.slots)
            ..removeWhere((name, _) => freed.contains(name)),
        );
      }
      return result.withErrors(errors);
    } catch (e) {
      final reason = e is StateError ? e.message : '$e';
      return NteApplyResult(
        errors: {...errors, for (final name in folders.keys) name: reason},
      );
    }
  }

  /// Copies [folders], mod name to library folder, into their [slots] or takes
  /// them out of the game. Returns with the result the mods that have no files
  /// there any more, whose slots are free again. Static and fed only plain
  /// data, so the closure cannot drag anything unsendable into the isolate.
  static Future<(NteApplyResult, Set<String>)> _switchFiles(
    String gameRoot,
    Map<String, int> slots,
    Map<String, String> folders,
    bool enabled,
  ) => Isolate.run(() async {
    final store = MemorySlotStore();
    await store.save(slots);
    final installer = DeadlockModInstaller(gameRoot: gameRoot, slots: store);
    final applied = <String>[];
    final locked = <String>[];
    final errors = <String, String>{};
    for (final MapEntry(key: name, value: folder) in folders.entries) {
      try {
        if (enabled) {
          final _ = await installer.enable(name, folder);
        } else {
          await installer.disable(name);
        }
        applied.add(name);
      } catch (e) {
        if (NteModInstaller.isLockedError(e)) {
          locked.add(name);
        } else {
          errors[name] = e is StateError ? e.message : '$e';
        }
        if (!enabled) continue;
        try {
          await installer.disable(name);
        } on FileSystemException {
          // Half a mod that cannot be removed keeps its slot, so switching
          // it off later still finds the files.
        }
      }
    }
    return (
      NteApplyResult(applied: applied, locked: locked, errors: errors),
      folders.keys.toSet().difference(store.slots.keys.toSet()),
    );
  });

  /// Puts the addons entry back after a game update dropped it.
  ///
  /// Returns whether anything had to be repaired, so the UI can say why the
  /// mods were gone.
  Future<bool> repairGameinfo() async {
    if (!gameinfo.exists) return false;

    final repaired = gameinfo.ensurePatched();
    if (repaired) {
      AppLog.warn(
        'gameinfo.gi lost its addons search path and has been repaired',
        details: 'A Deadlock update overwrites the file, which stops every '
            'installed mod from loading.\nfile: ${gameinfo.path}',
      );
    }

    return repaired;
  }

  /// Moves a mod to another load-order slot, swapping with whoever is there.
  Future<void> setSlot(String modName, int slot) =>
      installer.setSlot(modName, slot);

  @override
  Future<NteApplyResult> setCategory(String modName, String? category) =>
      setAllCategories([modName], category);

  @override
  Future<NteApplyResult> setAllCategories(
    List<String> modNames,
    String? category,
  ) async => await config.setModGroups(gameType.key, modNames, category)
      ? const NteApplyResult()
      : NteApplyResult(
          errors: {
            for (final name in modNames) name: 'Could not save the change',
          },
        );

  @override
  String? previewImageFor(String modName) => library.previewImageFor(modName);

  @override
  String setPreviewImage(
    String modName,
    List<int> bytes, {
    String extension = 'png',
  }) => library.setPreviewImage(modName, bytes, extension: extension);

  @override
  bool clearPreviewImage(String modName) => library.clearPreviewImage(modName);

  @override
  bool isFavorite(String modName) =>
      config.deadlockFavoriteMods.contains(modName);

  @override
  Future<void> toggleFavorite(String modName) async {
    final favorites = config.deadlockFavoriteMods.toSet();
    favorites.contains(modName)
        ? favorites.remove(modName)
        : favorites.add(modName);

    await config.setDeadlockFavoriteMods(favorites.toList());
  }

  /// Uninstalls the mod, then drops it from the library and the config.
  @override
  Future<void> delete(String modName) async {
    await installer.disable(modName);
    library.deleteMod(modName);

    await config.setDeadlockModCategory(modName, null);
    await config.setDeadlockFavoriteMods(
      config.deadlockFavoriteMods.where((name) => name != modName).toList(),
    );
  }

  /// Renames a mod, carrying its slot, category and favourite flag across.
  ///
  /// An installed mod is uninstalled first: its files in the game folder are
  /// named after its slot, and the slot is keyed by the old name.
  @override
  Future<NteMod> rename(String oldName, String newName) async {
    final wasEnabled = installer.isEnabled(oldName);
    if (wasEnabled) await installer.disable(oldName);

    final renamed = library.renameMod(oldName, newName);

    final category = config.deadlockModCategories[oldName];
    if (category != null) {
      await config.setDeadlockModCategory(oldName, null);
      await config.setDeadlockModCategory(renamed.name, category);
    }

    final favorites = config.deadlockFavoriteMods.toSet();
    if (favorites.remove(oldName)) {
      favorites.add(renamed.name);
      await config.setDeadlockFavoriteMods(favorites.toList());
    }

    if (wasEnabled) await setEnabled(renamed.name, true);

    return renamed.copyWith(category: category);
  }
}
