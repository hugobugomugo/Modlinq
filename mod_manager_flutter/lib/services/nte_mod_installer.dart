import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../integrity/file_scan.dart';
import '../models/nte_mod.dart';
import '../packs/pack_manifest.dart';

/// Where a mod's files are below `~mods`.
class PakPlacement {
  /// The folder the mod counts as installed in.
  final String home;

  /// Every file that belongs into [home], to its library file.
  final Map<String, String> copies;

  /// Whether all of [copies] are there.
  final bool complete;

  /// The mod's files that were found, by mod folder.
  final Map<String, List<String>> _found;

  const PakPlacement._(this.home, this.copies, this.complete, this._found);

  /// What the game has too much of the mod, by folder: a second copy, a
  /// broken one, and for a mod that is off whatever is there of it.
  Map<String, List<String>> leftovers({required bool enabled}) {
    final keepsHome = enabled || complete;
    final leftovers = {
      for (final MapEntry(key: folder, value: files) in _found.entries)
        folder: folder == home && keepsHome
            ? [for (final file in files) if (_isBroken(file)) file]
            : files,
    };
    return leftovers..removeWhere((_, files) => files.isEmpty);
  }

  /// Old versions took a zip's `Skin\a.pak` for one file name, which the game
  /// loads and nothing removes.
  static bool _isBroken(String path) => p.basename(path).contains(r'\');
}

/// Installs and removes Unreal pak mods in a game folder.
///
/// `.pak` content goes into `Content/Paks/~mods`, optionally inside a category
/// subfolder. `.asi` plugins go next to the game binary. The library copy is
/// never touched, so disabling only ever removes generated files.
class NteModInstaller {
  final String gameRoot;
  final String pakTarget;
  final String asiTarget;

  /// NTE's own layout below its install folder.
  NteModInstaller(this.gameRoot)
    : pakTarget = p.join(
        gameRoot, 'Client', 'WindowsNoEditor', 'HT', 'Content', 'Paks', '~mods',
      ),
      asiTarget = p.join(
        gameRoot, 'Client', 'WindowsNoEditor', 'HT', 'Binaries', 'Win64',
      );

  /// Any other Unreal game: the caller names the `~mods` and binaries folders.
  NteModInstaller.forPaths({
    required this.gameRoot,
    required this.pakTarget,
    required this.asiTarget,
  }) {
    if (!p.isWithin(gameRoot, pakTarget)) {
      throw ArgumentError.value(pakTarget, 'pakTarget', 'must be inside $gameRoot');
    }
    if (!p.isWithin(gameRoot, asiTarget)) {
      throw ArgumentError.value(asiTarget, 'asiTarget', 'must be inside $gameRoot');
    }
  }

  /// Windows reports an open handle as a sharing violation. Other platforms do
  /// not lock files this way, so nothing is ever classified as locked there.
  static bool isLockedError(Object error) {
    if (error is! FileSystemException) return false;
    final code = error.osError?.errorCode;
    return Platform.isWindows && (code == 32 || code == 33);
  }

  /// Enables [mod], replacing any copy already installed elsewhere.
  void enable(NteMod mod) {
    if (!mod.isInstallable) {
      throw StateError('Mod "${mod.name}" has no .pak or .asi files to install');
    }

    if (mod.isPak) {
      // Remove stale copies first so a category change cannot leave duplicates.
      _removePakMod(mod);

      final destination = _pakDirFor(mod);
      Directory(destination).createSync(recursive: true);

      for (final file in mod.files) {
        final relative = p.relative(file, from: mod.dirPath);
        _copyFile(file, p.join(destination, relative));
      }
    }

    if (mod.isAsi) {
      for (final file in mod.files) {
        final relative = p.relative(file, from: mod.dirPath);
        _copyFile(file, p.join(asiTarget, relative));
      }
    }
  }

  /// Removes [mod]'s installed files from the game folder.
  void disable(NteMod mod) {
    if (mod.isPak) _removePakMod(mod);

    if (mod.isAsi) {
      for (final file in mod.files) {
        final relative = p.relative(file, from: mod.dirPath);
        final installed = File(p.join(asiTarget, relative));
        if (installed.existsSync()) installed.deleteSync();
      }
    }
  }

  /// Whether every file of [mod] is present in the game folder.
  bool isEnabled(NteMod mod) {
    if (!mod.isInstallable) return false;

    if (mod.isPak) {
      // Every place counts, not only the first: a broken leftover at the root
      // would otherwise hide a complete copy in a category, and the mod would
      // be copied again on every load.
      final complete = _pakPlaces(mod.name).any((dir) => _hasAllFiles(mod, dir));
      if (!complete) return false;
    }

    if (mod.isAsi && !_hasAllFiles(mod, asiTarget)) return false;

    return true;
  }

  /// Whether every file of [mod] is below [dir].
  bool _hasAllFiles(NteMod mod, String dir) {
    if (dir.isEmpty) throw ArgumentError.value(dir, 'dir', 'must not be empty');
    if (mod.files.isEmpty) return false;

    return mod.files.every((file) {
      final relative = p.relative(file, from: mod.dirPath);
      return File(p.join(dir, relative)).existsSync();
    });
  }

  /// Finds [mod]'s files below `~mods`, in its own folder and in others.
  PakPlacement placementOf(NteMod mod) {
    if (mod.files.isEmpty) throw ArgumentError.value(mod.files, 'mod.files');
    final expected = _pakDirFor(mod);
    final found = <String, List<String>>{};
    final seen = <String>{};
    for (final place in [expected, ..._pakPlaces(mod.name)]) {
      // Unlike existsSync no error below a category that cannot be read.
      if (!FileSystemEntity.isDirectorySync(place)) continue;
      // One folder can go by two names: other case, or a linked category.
      if (!seen.add(Directory(place).resolveSymbolicLinksSync())) continue;
      if (place != expected && _isPartOfAnotherMod(mod, place)) continue;
      found[place] = _ownFilesIn(mod, place);
    }

    final complete = found.keys.where((dir) => _hasAllFiles(mod, dir));
    final started = found.keys.where(
      (dir) => !found[dir]!.every(PakPlacement._isBroken),
    );
    final home = complete.firstOrNull ?? started.firstOrNull ?? expected;
    return PakPlacement._(
      home,
      _copiesBelow(home, mod),
      complete.isNotEmpty,
      found,
    );
  }

  /// Where [mod]'s files go next to the game binary, to its library files.
  /// Empty for a mod without a plugin.
  Map<String, String> pluginCopiesOf(NteMod mod) =>
      mod.isAsi ? _copiesBelow(asiTarget, mod) : const {};

  static Map<String, String> _copiesBelow(String dir, NteMod mod) {
    if (dir.isEmpty) throw ArgumentError.value(dir, 'dir', 'must not be empty');
    return {
      for (final file in mod.files)
        p.join(dir, p.relative(file, from: mod.dirPath)): file,
    };
  }

  /// Whether [place] only looks like a category holding [mod], and is really
  /// a subfolder of the mod next to it.
  static bool _isPartOfAnotherMod(NteMod mod, String place) {
    if (mod.name.isEmpty) throw ArgumentError.value(mod.name, 'mod.name');
    final parent = p.basename(p.dirname(place));
    final library = p.dirname(mod.dirPath);
    return Directory(p.join(library, parent, mod.name)).existsSync();
  }

  /// The files below [dir] that the library folder of [mod] has as well, by
  /// their path or by the one a broken name stands for.
  static List<String> _ownFilesIn(NteMod mod, String dir) {
    if (dir.isEmpty) throw ArgumentError.value(dir, 'dir', 'must not be empty');
    final own = <String>[];
    for (final entity in walkBoundedSync(dir, maxFilesPerMod).entries) {
      if (entity is! File) continue;
      final path = relativePosix(dir, entity.path).replaceAll(r'\', '/');
      if (!isSafePackPath(path)) continue;
      if (File(pathBelow(mod.dirPath, path)).existsSync()) own.add(entity.path);
    }
    return own..sort();
  }

  /// The category a mod is currently installed under, if any.
  String? installedCategoryOf(String modName) {
    final dir = _findInstalledPakDir(modName);
    if (dir == null) return null;

    final parent = p.dirname(dir);
    return p.equals(parent, pakTarget) ? null : p.basename(parent);
  }

  /// Applies the desired enabled state for [mods], collecting per-mod failures
  /// instead of aborting, so one locked mod cannot block the rest.
  ///
  /// [reinstall] copies mods that are on already once more, which moves them
  /// to their category.
  NteApplyResult apply(
    Iterable<NteMod> mods,
    Set<String> enabledNames, {
    bool reinstall = false,
  }) {
    final applied = <String>[];
    final locked = <String>[];
    final errors = <String, String>{};

    for (final mod in mods) {
      if (!mod.isInstallable) continue;

      final shouldEnable = enabledNames.contains(mod.name);
      // Half a mod counts as off, but the game still loads what is there.
      final isThere =
          isEnabled(mod) ||
          (!shouldEnable && mod.isPak && _findInstalledPakDir(mod.name) != null);
      if (!reinstall && isThere == shouldEnable) continue;

      try {
        shouldEnable ? enable(mod) : disable(mod);
        applied.add(mod.name);
      } catch (e) {
        if (isLockedError(e)) {
          locked.add(mod.name);
        } else {
          errors[mod.name] = e.toString();
        }
      }
    }

    return NteApplyResult(applied: applied, locked: locked, errors: errors);
  }

  /// [apply] without holding up the window: mods can be gigabytes.
  Future<NteApplyResult> applyInBackground(
    List<NteMod> mods,
    Set<String> enabledNames, {
    bool reinstall = false,
  }) async {
    if (mods.isEmpty) return const NteApplyResult();
    return Isolate.run(() => apply(mods, enabledNames, reinstall: reinstall));
  }

  String _pakDirFor(NteMod mod) {
    final category = mod.category;
    return category == null || category.isEmpty
        ? p.join(pakTarget, mod.name)
        : p.join(pakTarget, category, mod.name);
  }

  /// Looks for an installed mod folder at the root of `~mods` and one level
  /// down, which is where category subfolders put it.
  String? _findInstalledPakDir(String modName) {
    for (final dir in _pakPlaces(modName)) {
      if (Directory(dir).existsSync()) return dir;
    }

    return null;
  }

  /// Every folder [modName] may be installed in: the root of `~mods` first,
  /// then each category.
  List<String> _pakPlaces(String modName) {
    if (modName.isEmpty) throw ArgumentError.value(modName, 'modName');

    return [
      p.join(pakTarget, modName),
      for (final category in _categoryDirs()) p.join(category, modName),
    ];
  }

  /// Removes [mod]'s copies at the root of `~mods` and in every category.
  ///
  /// Only the mod's own files go, never whole folders: users hand-install
  /// into `~mods` too, and a folder of theirs may share the mod's name.
  void _removePakMod(NteMod mod) {
    for (final installedDir in _pakPlaces(mod.name)) {
      if (!p.isWithin(pakTarget, installedDir)) {
        throw StateError('$installedDir is outside $pakTarget');
      }
      if (Directory(installedDir).existsSync()) _removeOwnFiles(mod, installedDir);
    }
  }

  /// Deletes [mod]'s files below [installedDir].
  void _removeOwnFiles(NteMod mod, String installedDir) =>
      removeFiles(installedDir, _copiesBelow(installedDir, mod).keys);

  /// Deletes [files] below [installedDir], then every folder that this left
  /// empty, deepest first, up to and including [installedDir].
  static void removeFiles(String installedDir, Iterable<String> files) {
    final folders = <String>{installedDir};
    for (final file in files) {
      final installed = File(file);
      if (!p.isWithin(installedDir, installed.path)) {
        throw StateError('${installed.path} is outside $installedDir');
      }
      if (installed.existsSync()) installed.deleteSync();

      var folder = p.dirname(installed.path);
      for (var depth = 0; depth < 32 && p.isWithin(installedDir, folder); depth++) {
        folders.add(folder);
        folder = p.dirname(folder);
      }
    }

    final deepestFirst = folders.toList()
      ..sort((a, b) => p.split(b).length.compareTo(p.split(a).length));
    for (final folder in deepestFirst) {
      final dir = Directory(folder);
      try {
        if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
      } on FileSystemException {
        // Locked or vanished: leaving an empty folder behind is harmless.
      }
    }
  }

  List<String> _categoryDirs() {
    final root = Directory(pakTarget);
    if (!root.existsSync()) return const [];

    try {
      return root.listSync().whereType<Directory>().map((d) => d.path).toList();
    } catch (_) {
      return const [];
    }
  }

  void _copyFile(String source, String destination) {
    Directory(p.dirname(destination)).createSync(recursive: true);
    // Under another name until it is whole: closing the app in the middle
    // would leave a cut-off file that counts as installed.
    final part = File('$destination.modlinq-part');
    try {
      final _ = File(source).copySync(part.path);
      final _ = part.renameSync(destination);
    } on FileSystemException {
      if (part.existsSync()) part.deleteSync();
      rethrow;
    }
  }
}
