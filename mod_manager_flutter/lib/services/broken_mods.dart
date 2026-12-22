import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../utils/mod_name.dart';
import 'config_service.dart';

/// One library mod the old archive import left without its ini.
@immutable
class BrokenMod {
  /// Library name. The reinstall keeps it, and with it tags and preview.
  final String name;

  /// GameBanana id the mod was installed from.
  final int modId;

  /// Library folders the import split off as `<name> - <subfolder>`.
  final List<String> parts;

  const BrokenMod({
    required this.name,
    required this.modId,
    required this.parts,
  });
}

/// What [BrokenMods.scan] found in one library.
@immutable
class BrokenModScan {
  final List<BrokenMod> mods;

  /// Installs recorded by GameBanana id only. Nothing ties them to a library
  /// folder, so they are not checked.
  final int unnamed;

  const BrokenModScan({required this.mods, required this.unnamed});

  static const BrokenModScan empty = BrokenModScan(mods: [], unnamed: 0);

  int get partCount {
    var count = 0;
    for (final mod in mods) {
      count += mod.parts.length;
    }
    return count;
  }
}

/// Finds and backs up what the old archive import broke.
///
/// Until it was fixed, an archive with an ini at its root next to subfolders
/// imported as the subfolders alone: a mod folder with no ini anywhere, and
/// siblings named `<mod> - Buffers`, `<mod> - Meshes`. None of that loads.
class BrokenMods {
  BrokenMods._();

  /// Entries one mod's walk looks at. A walk that reaches it counts the mod
  /// as healthy: a mod is only ever touched when it is known to be broken.
  static const int maxWalkEntries = 20000;

  /// Library folders looked at.
  static const int maxLibraryEntries = 20000;

  /// Entries one backup copy takes.
  static const int maxCopyEntries = 200000;

  /// [scan] of [gameKey]'s library, in an isolate of its own: a walk over a
  /// big library would otherwise stall the window.
  static Future<BrokenModScan> scanGame(
    ConfigService config,
    String gameKey,
  ) async {
    if (!ConfigService.xxmiGames.contains(gameKey)) {
      throw ArgumentError.value(gameKey, 'gameKey', 'not an XXMI game');
    }
    final library = config.xxmiModsPathOf(gameKey);
    if (library == null || library.isEmpty) return BrokenModScan.empty;

    final found = await _scanApart(
      library,
      config.marketplaceInstalls(gameKey),
    );
    if (found.mods.length > maxLibraryEntries) {
      throw StateError('more broken mods than library folders');
    }
    return found;
  }

  /// Kept apart so the isolate gets only these two values to copy.
  static Future<BrokenModScan> _scanApart(
    String library,
    Map<String, String?> installs,
  ) {
    if (library.isEmpty) throw ArgumentError.value(library, 'library');
    if (installs.length > maxLibraryEntries) {
      throw ArgumentError.value(installs.length, 'installs', 'too many');
    }
    return Isolate.run(() => scan(library, installs));
  }

  /// Broken marketplace mods in [library], and their split parts.
  ///
  /// [installs] maps GameBanana ids to library names, as the config records
  /// them. A mod is broken when it came from the marketplace and holds no ini
  /// at any depth. A part is a folder without ini named `<broken mod> - x`
  /// that is not itself a marketplace install.
  static Future<BrokenModScan> scan(
    String library,
    Map<String, String?> installs, {
    int walkCap = maxWalkEntries,
  }) async {
    if (library.isEmpty) throw ArgumentError.value(library, 'library');
    if (walkCap <= 0) throw ArgumentError.value(walkCap, 'walkCap');

    var unnamed = 0;
    final named = <String>{};
    for (final name in installs.values) {
      name == null ? unnamed++ : named.add(name);
    }

    final folders = await _libraryFolders(library);
    final broken = <String, int>{};
    for (final MapEntry(key: id, value: name) in installs.entries) {
      final modId = int.tryParse(id);
      if (name == null || modId == null || modId <= 0) continue;
      if (!folders.contains(name)) continue;
      if (await hasIni(p.join(library, name), walkCap) != false) continue;
      broken[name] = modId;
    }

    final parts = await _partsOf(library, folders, broken, named, walkCap);
    final mods = [
      for (final MapEntry(key: name, value: modId) in broken.entries)
        BrokenMod(name: name, modId: modId, parts: parts[name] ?? const []),
    ]..sort((a, b) => a.name.compareTo(b.name));

    if (mods.length > installs.length) {
      throw StateError('more broken mods than installs');
    }
    return BrokenModScan(mods: mods, unnamed: unnamed);
  }

  /// Mod folders in [library], the way the mods page lists them.
  static Future<Set<String>> _libraryFolders(String library) async {
    if (library.isEmpty) throw ArgumentError.value(library, 'library');
    final dir = Directory(library);
    final folders = <String>{};
    if (!dir.existsSync()) return folders;

    var seen = 0;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (++seen > maxLibraryEntries) break;
        final name = p.basename(entity.path);
        if (entity is! Directory) continue;
        if (name.startsWith('.') || name.startsWith('__')) continue;
        folders.add(name);
      }
    } on FileSystemException {
      return <String>{};
    }

    if (folders.length > maxLibraryEntries) {
      throw StateError('library listing overran its cap');
    }
    return folders;
  }

  /// True when [dir] holds an ini, false when its whole tree has none, null
  /// when that cannot be told: cap reached, a link inside, unreadable.
  static Future<bool?> hasIni(String dir, int cap) async {
    if (dir.isEmpty) throw ArgumentError.value(dir, 'dir');
    if (cap <= 0) throw ArgumentError.value(cap, 'cap');

    var seen = 0;
    try {
      final entries = Directory(dir).list(recursive: true, followLinks: false);
      await for (final entity in entries) {
        if (p.basename(entity.path).toLowerCase().endsWith('.ini')) {
          return true;
        }
        if (entity is Link) return null;
        if (++seen >= cap) return null;
      }
    } on FileSystemException {
      return null;
    }
    return false;
  }

  /// Split parts per broken mod, sorted by name.
  static Future<Map<String, List<String>>> _partsOf(
    String library,
    Set<String> folders,
    Map<String, int> broken,
    Set<String> named,
    int walkCap,
  ) async {
    if (walkCap <= 0) throw ArgumentError.value(walkCap, 'walkCap');
    final parts = <String, List<String>>{};
    if (broken.isEmpty) return parts;

    for (final folder in folders) {
      if (named.contains(folder)) continue;
      final base = _baseOf(folder, named);
      if (base == null || !broken.containsKey(base)) continue;
      if (await hasIni(p.join(library, folder), walkCap) != false) continue;
      (parts[base] ??= <String>[]).add(folder);
    }

    for (final list in parts.values) {
      list.sort();
    }
    if (parts.length > broken.length) throw StateError('parts without base');
    return parts;
  }

  /// The longest install name [folder] starts with followed by " - ".
  ///
  /// Names near [ModName.maxLength] had the " - x" cut off on import, which
  /// left `<name> -` or `<name> (2)`, so for those any longer name counts.
  static String? _baseOf(String folder, Set<String> named) {
    if (folder.isEmpty) throw ArgumentError.value(folder, 'folder');
    String? best;
    for (final name in named) {
      final cut =
          name.length >= ModName.maxLength - 3 &&
          folder.length > name.length &&
          folder.startsWith(name);
      if (!cut && !folder.startsWith('$name - ')) continue;
      if (best == null || name.length > best.length) best = name;
    }
    if (best != null && best.length >= folder.length) {
      throw StateError('base "$best" is not shorter than "$folder"');
    }
    return best;
  }

  /// `<dataRoot>/backup/broken-<date>/<gameKey>`.
  static String backupDir(String dataRoot, String gameKey, DateTime now) {
    if (dataRoot.isEmpty) throw ArgumentError.value(dataRoot, 'dataRoot');
    if (gameKey.isEmpty || gameKey != p.basename(gameKey)) {
      throw ArgumentError.value(gameKey, 'gameKey');
    }

    String two(int n) => n.toString().padLeft(2, '0');
    final day = '${now.year}-${two(now.month)}-${two(now.day)}';
    return p.join(dataRoot, 'backup', 'broken-$day', gameKey);
  }

  /// Moves [source] into [backupDir] and returns where it landed. An older
  /// backup of the same name is kept; this one gets a " (2)" name instead.
  ///
  /// The backup usually lives on another drive than the library, where a
  /// rename cannot go: the folder is then copied, the copy checked, and only
  /// then the original removed.
  static Future<String> moveToBackup(String source, String backupDir) async {
    final dir = Directory(source);
    if (!dir.existsSync()) throw FileSystemException('folder is gone', source);
    if (p.equals(source, backupDir) || p.isWithin(source, backupDir)) {
      throw ArgumentError.value(backupDir, 'backupDir', 'inside the source');
    }

    final backup = Directory(backupDir)..createSync(recursive: true);
    final taken = <String>{
      for (final entity in backup.listSync(followLinks: false))
        p.basename(entity.path),
    };
    final target = p.join(backupDir, ModName.unique(p.basename(source), taken));

    try {
      dir.renameSync(target);
    } on FileSystemException catch (e) {
      // Anything but another drive, such as a file the game holds open,
      // would also stop the delete halfway through the folder.
      if (!_otherDrive(e)) rethrow;
      await copyVerified(source, target);
      await dir.delete(recursive: true);
    }

    if (!Directory(target).existsSync()) {
      throw FileSystemException('backup did not land', target);
    }
    return target;
  }

  /// Whether a rename failed only because the target is on another drive.
  static bool _otherDrive(FileSystemException e) {
    final code = e.osError?.errorCode;
    if (code == null) return false;
    if (code < 0) throw StateError('negative error code $code');
    return code == (Platform.isWindows ? _notSameDevice : _exdev);
  }

  /// EXDEV on Linux and macOS.
  static const int _exdev = 18;

  /// ERROR_NOT_SAME_DEVICE on Windows.
  static const int _notSameDevice = 17;

  /// Copies [source] to [target] and fails unless every file arrived whole.
  static Future<void> copyVerified(String source, String target) async {
    if (!Directory(source).existsSync()) {
      throw FileSystemException('folder is gone', source);
    }
    if (FileSystemEntity.typeSync(target, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw FileSystemException('target exists', target);
    }

    Directory(target).createSync(recursive: true);
    var seen = 0;
    final entries = Directory(source).list(recursive: true, followLinks: false);
    await for (final entity in entries) {
      if (++seen > maxCopyEntries) {
        throw FileSystemException('more than $maxCopyEntries entries', source);
      }
      final dest = p.join(target, p.relative(entity.path, from: source));
      if (entity is Directory) {
        Directory(dest).createSync(recursive: true);
      } else if (entity is File) {
        Directory(p.dirname(dest)).createSync(recursive: true);
        await entity.copy(dest);
      } else if (entity is Link) {
        Link(dest).createSync(entity.targetSync());
      }
    }

    final (wantFiles, wantBytes) = await _tally(source);
    final (gotFiles, gotBytes) = await _tally(target);
    if (wantFiles != gotFiles || wantBytes != gotBytes) {
      throw FileSystemException('copy is incomplete', target);
    }
  }

  /// Files, links and bytes under [dir].
  static Future<(int, int)> _tally(String dir) async {
    if (!Directory(dir).existsSync()) throw FileSystemException('gone', dir);
    var entries = 0;
    var bytes = 0;
    await for (final entity in Directory(
      dir,
    ).list(recursive: true, followLinks: false)) {
      if (entity is Directory) continue;
      if (++entries > maxCopyEntries) {
        throw FileSystemException('more than $maxCopyEntries entries', dir);
      }
      if (entity is File) bytes += entity.lengthSync();
    }
    if (bytes < 0) throw StateError('negative size under $dir');
    return (entries, bytes);
  }
}
