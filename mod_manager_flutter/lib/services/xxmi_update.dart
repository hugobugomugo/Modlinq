import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/constants.dart';
import '../utils/mod_name.dart';
import 'app_log.dart';
import 'broken_mods.dart';
import 'ini_parser_service.dart';
import 'marketplace_installer.dart';
import 'marketplace_queue.dart';

/// Puts a newer download of an XXMI mod in place of its library folder.
///
/// The folder keeps its name and with it everything keyed by that: the link
/// in the game's Mods folder, the tag, the favourite, the profiles. The new
/// files are made ready in a hidden folder next to the mod, so swapping them
/// in takes only renames, and the old files go to the backup.
class XxmiUpdate {
  XxmiUpdate._();

  static const String _stagingPrefix = '.modlinq-update-';

  /// Age from which a staging folder belongs to an update that crashed.
  static const Duration _staleAfter = Duration(hours: 1);

  /// Updates mod [name] in [library] from [archive] and returns where its
  /// old files are now. Throws, with the mod untouched, when anything fails
  /// or [cancel] comes before the swap.
  static Future<String> run({
    required String library,
    required String name,
    required File archive,
    required String backupDir,
    MarketplaceCancel? cancel,
  }) async {
    if (library.isEmpty) throw ArgumentError.value(library, 'library');
    if (name.isEmpty || name.startsWith('.') || name != p.basename(name)) {
      throw ArgumentError.value(name, 'name');
    }
    final current = p.join(library, name);
    if (!Directory(current).existsSync()) {
      throw StateError('"$name" is no longer in the library');
    }

    final staging = stagingIn(library)..createSync();
    try {
      final folders = await MarketplaceInstaller.unpackFolders(
        archive,
        staging,
        cancel,
      );
      final (fresh, carried) = await _prepare(current, folders);
      cancel?.seal();
      final kept = await _swap(
        library,
        name,
        p.relative(fresh, from: library),
        backupDir,
      );
      AppLog.info(
        'Updated "$name", $carried settings kept, old files in $kept',
      );
      return kept;
    } finally {
      // Holds only new files. What a lock keeps here, the next update sweeps.
      await staging.delete(recursive: true).catchError((_) => staging);
    }
  }

  /// Everything before the swap. Only the unpacked files are written to.
  /// Static and fed only strings, so the closure cannot drag anything
  /// unsendable into the isolate; the same goes for [_swap].
  static Future<(String, int)> _prepare(String current, List<String> folders) =>
      Isolate.run(() {
        sweep(p.dirname(current));
        final fresh = pickFolder(current, folders);
        final carried = carrySettings(current, fresh);
        _keepCover(current, fresh);
        return (fresh, carried);
      });

  static Future<String> _swap(
    String library,
    String name,
    String fresh,
    String backupDir,
  ) => Isolate.run(
    () =>
        MarketplaceInstaller.replaceXxmiFolder(library, name, fresh, backupDir),
  );

  /// A folder in [library] for work that is not done yet. The library does
  /// not show it, and [sweep] deletes it when a crash left it behind.
  static Directory stagingIn(String library) {
    if (library.isEmpty) throw ArgumentError.value(library, 'library');
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return Directory(p.join(library, '$_stagingPrefix$stamp'));
  }

  /// Deletes what crashes left in [library].
  static void sweep(String library) {
    final limit = DateTime.now().subtract(_staleAfter).microsecondsSinceEpoch;
    for (final entity in Directory(library).listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is! Directory || !name.startsWith(_stagingPrefix)) continue;
      final stamp = int.tryParse(name.substring(_stagingPrefix.length));
      if (stamp == null || stamp > limit) continue;
      try {
        entity.deleteSync(recursive: true);
      } on FileSystemException {
        // Hidden from the library, and the next update tries again.
      }
    }
  }

  /// The one of [folders] that is a newer copy of library folder [current].
  ///
  /// An archive can hold several mods, which the installer files as mods of
  /// their own. Throws when none is clearly this one: the wrong files under
  /// a name the user knows are worse than no update.
  static String pickFolder(String current, List<String> folders) {
    final name = p.basename(current);
    final mods = [
      for (final folder in folders)
        if (_inisIn(folder).isNotEmpty) folder,
    ];
    if (mods.isEmpty) {
      throw StateError('The new download of "$name" has no ini to load');
    }
    if (mods.length == 1) return mods.single;

    final open = [
      for (final folder in mods)
        if (!_isModOfItsOwn(current, p.basename(folder))) folder,
    ];
    final mine = _filesIn(current);
    final alike = {
      for (final folder in open.isEmpty ? mods : open)
        folder: _likeness(mine, _filesIn(folder)),
    };
    for (final MapEntry(key: folder, value: score) in alike.entries) {
      final others = alike.entries.where((other) => other.key != folder);
      if (score.names > 0 && others.every((o) => _beats(score, o.value))) {
        return folder;
      }
    }
    final names = mods.take(5).map(p.basename).join(', ');
    throw StateError(
      'The new download holds several mods ($names) and none is clearly '
      '"$name". Install it as a new mod instead',
    );
  }

  /// Whether the library already has [folder] as a mod next to [current].
  /// The installer names the further folders of an archive that way.
  static bool _isModOfItsOwn(String current, String folder) {
    final name = p.basename(current);
    final sibling = ModName.sanitize('$name - $folder');
    if (sibling == null) return false;
    return Directory(p.join(p.dirname(current), sibling)).existsSync();
  }

  /// How many files two folders have in common, by name and by content.
  static ({int names, int contents}) _likeness(
    Map<String, String> mine,
    Map<String, String> theirs,
  ) {
    var names = 0;
    var contents = 0;
    for (final MapEntry(key: relative, value: path) in theirs.entries) {
      final own = mine[relative];
      if (own == null) continue;
      names++;
      if (_sameContent(own, path)) contents++;
    }
    return (names: names, contents: contents);
  }

  /// Better in one count and no worse in the other. Counts that disagree
  /// settle nothing.
  static bool _beats(
    ({int names, int contents}) a,
    ({int names, int contents}) b,
  ) =>
      a.names >= b.names &&
      a.contents >= b.contents &&
      (a.names > b.names || a.contents > b.contents);

  static bool _sameContent(String a, String b) {
    if (File(a).lengthSync() != File(b).lengthSync()) return false;
    return listEquals(File(a).readAsBytesSync(), File(b).readAsBytesSync());
  }

  /// Takes the user's settings in the inis of mod folder [from] over into
  /// those of [to]. Returns how many lines that changed.
  static int carrySettings(String from, String to) {
    final old = _inisIn(from);
    final fresh = _inisIn(to);
    var changed = 0;
    for (final MapEntry(key: relative, value: path) in fresh.entries) {
      final source = _counterpart(relative, old, fresh);
      if (source == null) continue;
      final lines = _linesOf(path);
      final count = IniParserService.carrySettings(_linesOf(source), lines);
      if (count == 0) continue;
      File(path).writeAsBytesSync(latin1.encode(lines.join('\n')));
      changed += count;
    }
    return changed;
  }

  /// The ini of [old] that [relative] of [fresh] is the new version of: the
  /// same path, else the same file name when only one of each has it, else
  /// the only ini there is.
  static String? _counterpart(
    String relative,
    Map<String, String> old,
    Map<String, String> fresh,
  ) {
    final same = old[relative];
    if (same != null) return same;

    bool isNamesake(String other) => p.basename(other) == p.basename(relative);
    final namesakes = old.keys.where(isNamesake).toList();
    if (namesakes.length == 1 && fresh.keys.where(isNamesake).length == 1) {
      return old[namesakes.single];
    }
    return old.length == 1 && fresh.length == 1 ? old.values.single : null;
  }

  /// Read byte for byte: mod inis come in UTF-8, GBK and worse, and every
  /// byte this does not understand has to survive.
  static List<String> _linesOf(String path) =>
      latin1.decode(File(path).readAsBytesSync()).split('\n');

  /// Keeps the cover in [from] when [to] brings none.
  static void _keepCover(String from, String to) {
    const names = AppConstants.imageFileNames;
    if (names.any((name) => File(p.join(to, name)).existsSync())) return;
    for (final name in names) {
      final cover = File(p.join(from, name));
      if (!cover.existsSync()) continue;
      final _ = cover.copySync(p.join(to, name));
      return;
    }
  }

  /// The inis below [dir] that the game loads. 3DMigoto skips files and
  /// folders whose name starts with DISABLED.
  static Map<String, String> _inisIn(String dir) => {
    for (final MapEntry(key: relative, value: path) in _filesIn(dir).entries)
      if (relative.endsWith('.ini') &&
          !p.split(relative).any((part) => part.startsWith('disabled')))
        relative: path,
  };

  /// Files below [dir], by relative path in lower case.
  static Map<String, String> _filesIn(String dir) {
    final entries = Directory(
      dir,
    ).listSync(recursive: true, followLinks: false);
    if (entries.length > BrokenMods.maxCopyEntries) {
      throw FileSystemException('too many entries', dir);
    }
    return {
      for (final entity in entries)
        if (entity is File)
          p.relative(entity.path, from: dir).toLowerCase(): entity.path,
    };
  }
}
