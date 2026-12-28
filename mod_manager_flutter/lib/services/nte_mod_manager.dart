import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/game_type.dart';
import '../models/nte_mod.dart';
import '../utils/nte_characters.dart';
import '../utils/path_helper.dart';
import 'app_log.dart';
import 'config_service.dart';
import 'game_process_watch.dart';
import 'nte_game_detection.dart';
import 'nte_loader_service.dart';
import 'nte_mod_installer.dart';
import 'nte_mods_adapter.dart';
import 'nte_mod_library.dart';

/// Shown wherever a loader or bundled-mod install waits for the NTE pack.
const String nteFilesDamagedMessage = 'NTE game files are damaged. Repair them under Games.';

/// Coordinates the NTE mod library, the game folder and stored settings.
///
/// The game folder is treated as derived state: enabled mods are whatever is
/// currently installed there. Settings only record intent, so a mod the game
/// had locked is retried on the next apply.
class NteModManager implements FileModManager {
  @override
  final NteModLibrary library;
  final NteModInstaller installer;
  final ConfigService config;

  /// Installs the mod loader on demand. Null when no valid game folder is
  /// configured, which is also how tests opt out of touching a loader.
  final NteLoaderService? loader;

  /// Asks whether the game is up. Only consulted when something changed, so a
  /// plain reload never pays for a process listing.
  final GameProcessWatch processes;

  /// False while the NTE pack is missing or failed verification: mods still
  /// copy, but the loader is never installed from unverified files.
  final bool loaderFilesReady;

  NteModManager({
    required this.library,
    required this.installer,
    required this.config,
    this.loader,
    GameProcessWatch? processes,
    this.loaderFilesReady = true,
  }) : processes = processes ?? GameProcessWatch();

  /// Builds a manager from stored config. Returns null when no valid game
  /// folder is configured yet.
  static NteModManager? fromConfig(ConfigService config, {bool loaderFilesReady = true}) {
    final gamePath = config.nteGamePath;
    if (gamePath == null || gamePath.isEmpty) return null;

    return NteModManager(
      library: NteModLibrary(
        resolveLibraryPath(config),
        hashes: config.libraryHashes?.forGame('nte'),
      ),
      installer: NteModInstaller(gamePath),
      config: config,
      loader: NteLoaderService.fromConfig(config),
      loaderFilesReady: loaderFilesReady,
    );
  }

  /// Where imported mods are stored. Defaults to a folder in the app data
  /// directory so the library survives game reinstalls.
  static String resolveLibraryPath(ConfigService config) {
    final configured = config.nteLibraryPath;
    if (configured != null && configured.isNotEmpty) return configured;

    return p.join(PathHelper.getAppDataPath(), 'nte_mods');
  }

  @override
  GameType get gameType => GameType.nte;

  /// All library mods, with their category and live installed state.
  @override
  List<NteMod> listMods() {
    final categories = config.nteModCategories;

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

  /// Categories currently in use, sorted for stable display.
  List<String> listCategories() {
    final categories = config.nteModCategories.values.toSet().toList();
    categories.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return categories;
  }

  /// Turns a single mod on or off, applying the change immediately.
  @override
  Future<NteApplyResult> setEnabled(String modName, bool enabled) =>
      setAllEnabled([modName], enabled);

  @override
  Future<NteApplyResult> setAllEnabled(List<String> modNames, bool enabled) async {
    final errors = <String, String>{};
    final mods = <NteMod>[];
    for (final name in modNames) {
      final mod = _resolve(name);
      if (mod == null) {
        errors[name] = 'Mod is no longer in the library';
      } else {
        mods.add(mod);
      }
    }
    if (mods.isEmpty) return NteApplyResult(errors: errors);

    final names = {for (final mod in mods) mod.name};
    final intent = config.nteEnabledMods.toSet();
    enabled ? intent.addAll(names) : intent.removeAll(names);
    await config.setNteEnabledMods(intent.toList());

    final loaderError = enabled ? await _ensureLoader() : null;
    final result = await installer.applyInBackground(
      mods,
      enabled ? names : const {},
    );
    return result.withErrors({...errors, loaderResultKey: ?loaderError});
  }

  /// Installs mods that should be enabled but are not, such as one the game
  /// had locked when it was toggled.
  ///
  /// This never uninstalls. Mods already present in the game folder are adopted
  /// into the stored intent, so mods enabled before this app managed them — or
  /// by any other tool — are kept rather than removed.
  @override
  Future<NteApplyResult> syncWithIntent() async {
    final mods = listMods();
    final installed = mods.where((mod) => mod.enabled).map((mod) => mod.name).toSet();
    final intent = config.nteEnabledMods.toSet();

    final adopted = {...intent, ...installed};
    if (adopted.length != intent.length) {
      await config.setNteEnabledMods(adopted.toList());
    }

    // Logged on every load, not only when something is wrong: "mods are on but
    // the game is vanilla" reports are undecidable without knowing whether the
    // loader was there, and the user only sends the log after the fact.
    _logLoaderStatus();

    // Checked even when nothing has to be installed: a game patch wipes the
    // loader out of Binaries/Win64 and leaves the mods untouched, so "nothing
    // missing" is exactly the case where the loader is silently gone.
    final repaired = await _repairLoaderIfNeeded();

    final missing = mods.where((mod) => adopted.contains(mod.name) && !mod.enabled);
    if (missing.isEmpty) {
      return NteApplyResult(
        loaderRepaired: repaired,
        gameRunning: repaired ? await _isGameRunning() : false,
      );
    }

    final loaderError = await _ensureLoader();
    final applied = _withLoaderError(
      installer.apply(missing, adopted),
      loaderError,
      loaderRepaired: repaired,
    );

    // Anything that reached the game folder just now is invisible to a session
    // that is already running, and locked files are the same story from the
    // other side.
    final changed = repaired || applied.applied.isNotEmpty || applied.hasFailures;

    return applied.copyWith(
      gameRunning: changed ? await _isGameRunning() : false,
    );
  }

  /// Records what the loader looks like right now, so a user-sent log answers
  /// "were the mods inert?" without a second round trip.
  void _logLoaderStatus() {
    final service = loader;
    if (service == null) {
      AppLog.debug('NTE loader status', details: 'no valid game folder configured');
      return;
    }

    final status = service.status;
    AppLog.debug(
      'NTE loader status: ${status.valid ? 'ok' : 'INCOMPLETE'}',
      details: 'dir: ${status.loaderDir}\n'
          'loader.asi: ${status.asiFound}, cutils: ${status.cutilsFound}, '
          'proxy: ${status.proxyFound} ${status.proxyNames.join(', ')}\n'
          'missing: ${status.missingFiles.isEmpty ? '-' : status.missingFiles.join(', ')}',
    );
  }

  /// Whether the configured edition's game process is up.
  Future<bool> _isGameRunning() async {
    final exe = loader?.edition.gameExe;
    if (exe == null) return false;

    final running = await processes.isRunning(exe);
    if (running) {
      AppLog.warn(
        'Game was running during a mod apply',
        details: '$exe is up. The loader is mapped at process start, so '
            'changes made now only take effect after restarting the game.',
      );
    }

    return running;
  }

  /// Key the loader reports failures under, so it reads as a mod row would.
  static const String loaderResultKey = 'Mod loader';

  /// Installs the loader if it is missing, so the first mod a user enables
  /// also brings the game folder into a state that can load it.
  ///
  /// Returns an error message when it could not be installed. A failure never
  /// blocks the mod copy itself: the files are still correct, only inert.
  Future<String?> _ensureLoader() async {
    final service = loader;
    if (service == null) return null;
    if (!loaderFilesReady) return service.status.valid ? null : nteFilesDamagedMessage;

    try {
      final status = await service.ensureInstalled();
      if (status.valid) return null;

      return 'Loader files missing: ${status.missingFiles.join(', ')}';
    } catch (e) {
      return 'Loader install failed: $e';
    }
  }

  /// Puts the loader back when it went missing, and says whether it had to.
  Future<bool> _repairLoaderIfNeeded() async {
    final service = loader;
    if (service == null || service.status.valid) return false;
    if (!loaderFilesReady) {
      AppLog.warn('Mod loader is missing, waiting for the NTE pack to be repaired');
      return false;
    }

    try {
      final status = await service.install();
      AppLog.warn(
        'Mod loader was missing and has been reinstalled',
        details: 'A game update replaces Binaries/Win64, which takes the '
            'loader with it. Mods stay installed but stop loading.\n'
            'loader dir: ${status.loaderDir}',
      );

      return status.valid;
    } catch (e, stack) {
      AppLog.error('Mod loader repair failed', error: e, stack: stack);
      return false;
    }
  }

  NteApplyResult _withLoaderError(
    NteApplyResult result,
    String? error, {
    bool loaderRepaired = false,
  }) {
    if (error == null) {
      return NteApplyResult(
        applied: result.applied,
        locked: result.locked,
        errors: result.errors,
        loaderRepaired: loaderRepaired,
      );
    }

    return NteApplyResult(
      applied: result.applied,
      locked: result.locked,
      errors: {...result.errors, loaderResultKey: error},
      loaderRepaired: loaderRepaired,
    );
  }

  /// Stores the character detected from each untagged mod's folder name.
  ///
  /// Deliberately metadata only: unlike [setCategory] it never reinstalls, so
  /// running it over a whole library cannot move files the game is using. The
  /// grid already groups by the same detection, so this only makes the
  /// grouping explicit and editable.
  ///
  /// Returns the tags it added, keyed by mod name.
  Future<Map<String, String>> autoTagAll() async {
    final tagged = <String, String>{};

    for (final mod in listMods()) {
      final existing = mod.category;
      if (existing != null && existing.isNotEmpty) continue;

      final detected = detectNteCharacter(mod.name);
      if (detected == null) continue;

      await config.setNteModCategory(mod.name, detected);
      tagged[mod.name] = detected;
    }

    return tagged;
  }

  /// Moves a mod into [category], or to the root when null. The mod is
  /// reinstalled so the game folder matches its new grouping.
  @override
  Future<NteApplyResult> setCategory(String modName, String? category) =>
      setAllCategories([modName], category);

  @override
  Future<NteApplyResult> setAllCategories(
    List<String> modNames,
    String? category,
  ) async {
    if (!await config.setModGroups(gameType.key, modNames, category)) {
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

  /// Renames a mod, carrying its category, enabled state and favourite flag
  /// across to the new name.
  ///
  /// An enabled mod is uninstalled first, because the copy in the game folder
  /// is keyed by the old name and would otherwise be left behind.
  @override
  Future<NteMod> rename(String oldName, String newName) async {
    final existing = _resolve(oldName);
    if (existing == null) {
      throw StateError('Mod "$oldName" is not in the library');
    }

    final wasEnabled = installer.isEnabled(existing);
    if (wasEnabled) installer.disable(existing);

    final renamed = library.renameMod(oldName, newName);

    final category = config.nteModCategories[oldName];
    if (category != null) {
      await config.setNteModCategory(oldName, null);
      await config.setNteModCategory(renamed.name, category);
    }

    final intent = config.nteEnabledMods.toSet();
    if (intent.remove(oldName)) intent.add(renamed.name);
    await config.setNteEnabledMods(intent.toList());

    final favorites = config.nteFavoriteMods.toSet();
    if (favorites.remove(oldName)) favorites.add(renamed.name);
    await config.setNteFavoriteMods(favorites.toList());

    final withCategory = renamed.copyWith(category: category);
    if (wasEnabled) installer.enable(withCategory);

    return withCategory.copyWith(enabled: wasEnabled);
  }

  @override
  bool isFavorite(String modName) => config.nteFavoriteMods.contains(modName);

  @override
  Future<void> toggleFavorite(String modName) async {
    final favorites = config.nteFavoriteMods.toSet();
    favorites.contains(modName) ? favorites.remove(modName) : favorites.add(modName);
    await config.setNteFavoriteMods(favorites.toList());
  }

  /// Stores a preview image for a mod and returns its path.
  @override
  String setPreviewImage(String modName, List<int> bytes, {String extension = 'png'}) =>
      library.setPreviewImage(modName, bytes, extension: extension);

  @override
  String? previewImageFor(String modName) => library.previewImageFor(modName);

  @override
  bool clearPreviewImage(String modName) => library.clearPreviewImage(modName);

  /// Imports mod folders and archives into the library.
  ///
  /// Returns the imported mods; [skipped] collects sources that held no
  /// installable files or already existed, with the reason.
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
          skipped[p.basename(path)] = 'No .pak or .asi files found';
        } else {
          imported.add(mod);
        }
      } catch (e) {
        skipped[p.basename(path)] = e is StateError ? e.message : e.toString();
      }
    }

    return imported;
  }

  /// Removes a mod from the game folder and then from the library.
  @override
  Future<void> delete(String modName) async {
    final mod = _resolve(modName);
    if (mod != null) {
      try {
        installer.disable(mod);
      } catch (_) {
        // The library copy is removed regardless; a locked game file is
        // cleaned up by the next sync.
      }
    }

    library.deleteMod(modName);
    await config.setNteModCategory(modName, null);

    final intent = config.nteEnabledMods..remove(modName);
    await config.setNteEnabledMods(intent);

    final favorites = config.nteFavoriteMods..remove(modName);
    await config.setNteFavoriteMods(favorites);
  }

  NteMod? _resolve(String modName) {
    final mod = library.findMod(modName);
    return mod?.copyWith(category: config.nteModCategories[modName]);
  }
}
