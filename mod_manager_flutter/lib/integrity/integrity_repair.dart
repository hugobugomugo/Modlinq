import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../models/game_type.dart';
import '../services/archive_service.dart';
import '../services/config_service.dart';
import '../services/gamebanana_client.dart';
import '../services/marketplace_installer.dart';
import '../services/marketplace_queue.dart';
import '../services/mod_manager_service.dart';
import '../services/nte_mod_installer.dart';
import '../services/platform_service.dart';
import 'file_scan.dart';
import 'installed_mods_check.dart';
import 'integrity_finding.dart';
import 'library_hashes.dart';
import 'mod_check_input.dart';

const String _changed = 'Changed since the check, run it again';
const String _notSet = "Set the folders on this game's settings page first";

/// Why [action] has to wait, or null. The library of a linked game is only
/// changed while that game is selected.
String? waitsForSelection(
  IntegrityFinding finding,
  FindingAction action,
  String selectedKey,
) {
  final key = finding.gameKey;
  if (key == null || key == selectedKey) return null;
  final game = GameTypeX.fromKey(key);
  if (modLayoutOf(game) != ModLayout.links) return null;
  return switch (action) {
    FindingAction.deleteMod || FindingAction.downloadAgain =>
      'Select ${game.displayName} in the sidebar to delete its mods or '
          'download them again.',
    _ => null,
  };
}

/// Carries out what the user chose to do about a finding.
///
/// The mods may have changed since the check, so everything is looked up
/// again first and only what the user was shown is touched.
class IntegrityRepairer {
  final ConfigService config;
  final LibraryHashStore hashes;
  final PlatformService platform;
  final ModManagerService linkedMods;
  final GameBananaClient client;
  final MarketplaceQueue queue;

  const IntegrityRepairer({
    required this.config,
    required this.hashes,
    required this.platform,
    required this.linkedMods,
    required this.client,
    required this.queue,
  });

  /// Null once done, else why not.
  Future<String?> run(IntegrityFinding finding, FindingAction action) async {
    final key = finding.gameKey;
    if (key == null) throw ArgumentError.value(key, 'finding', 'has no game');
    final input = ModCheckInput.read(GameTypeX.fromKey(key), config);
    if (input == null) return _notSet;
    final waits = waitsForSelection(finding, action, config.currentGame);
    if (waits != null) return waits;

    try {
      return await _carryOut(input, finding, action);
    } on FileSystemException catch (e) {
      if (NteModInstaller.isLockedError(e)) {
        return 'The game has the mod open, close it and try again';
      }
      return 'Could not change ${e.path ?? 'the files'}: '
          '${e.osError?.message ?? e.message}';
    }
  }

  Future<String?> _carryOut(
    ModCheckInput input,
    IntegrityFinding finding,
    FindingAction action,
  ) => switch (action) {
    FindingAction.relink || FindingAction.repoint =>
      finding.kind == FindingKind.modsFolderMissing
          ? _relinkAll(input)
          : _relink(input, finding),
    FindingAction.recordOn => _recordOn(input, finding),
    FindingAction.restoreMissing ||
    FindingAction.copyFromLibrary ||
    FindingAction.removeLeftover => _copiesInIsolate(input, finding, action),
    FindingAction.accept => _accept(input, finding.subject),
    FindingAction.forget => _forget(input, finding.subject),
    FindingAction.deleteMod => _delete(input, finding.subject),
    FindingAction.downloadAgain => _downloadAgain(input, finding.subject),
    FindingAction.repairPack || FindingAction.reinstallApp =>
      throw ArgumentError.value(action, 'action', 'not about a mod'),
  };

  Future<String?> _relink(ModCheckInput input, IntegrityFinding finding) async {
    if (!await _stillFound(input, finding)) return _changed;
    return _link(input, finding.subject);
  }

  /// Makes the mods folder again, with a link for every mod that is on.
  Future<String?> _relinkAll(ModCheckInput input) async {
    final folder = Directory(p.normalize(input.gameTarget));
    if (!folder.parent.existsSync()) {
      return 'Folder ${folder.parent.path} is missing';
    }
    folder.createSync();
    if (input.enabled.length > maxModsPerLibrary) throw StateError('too many');
    for (final name in input.enabled) {
      if (!Directory(p.join(input.libraryRoot, name)).existsSync()) continue;
      final path = p.join(input.gameTarget, name);
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type != FileSystemEntityType.notFound) continue;
      final error = await _link(input, name);
      if (error != null) return '$name: $error';
    }
    return null;
  }

  Future<String?> _link(ModCheckInput input, String name) async {
    if (name.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
    final folder = p.join(input.libraryRoot, name);
    if (!Directory(folder).existsSync()) return _changed;

    final path = p.join(input.gameTarget, name);
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      if (!await platform.removeModLink(path)) {
        return 'Could not remove the old link';
      }
    } else if (type != FileSystemEntityType.notFound) {
      return _changed;
    }
    final linked = await platform.createModLink(folder, path);
    return linked ? null : 'Could not create the link';
  }

  Future<String?> _recordOn(
    ModCheckInput input,
    IntegrityFinding finding,
  ) async {
    if (!await _stillFound(input, finding)) return _changed;
    final key = input.game.key;
    final name = finding.subject;
    final saved = input.layout == ModLayout.links
        ? await config.addXxmiActiveMod(key, name)
        : await config.setEnabledModsOf(key, [
            ...config.enabledModsOf(key),
            name,
          ]);
    return saved ? null : 'Could not save the change';
  }

  Future<String?> _accept(ModCheckInput input, String name) async {
    if (!_inLibrary(input, name)) return _changed;
    final dir = p.join(input.libraryRoot, name);
    final saved = await hashes.recordMod(input.game.key, dir);
    return saved ? null : 'Could not save the file records';
  }

  Future<String?> _forget(ModCheckInput input, String name) async {
    if (_inLibrary(input, name)) return _changed;
    final saved = await hashes.forgetMod(input.game.key, name);
    return saved ? null : 'Could not save the file records';
  }

  Future<String?> _delete(ModCheckInput input, String name) async {
    if (!_inLibrary(input, name)) return _changed;
    if (input.layout == ModLayout.links) {
      final deleted = await linkedMods.deleteMod(name);
      return deleted ? null : 'Could not delete the mod, see the log';
    }
    final manager = MarketplaceInstaller.fileManagerFor(input.game, config);
    if (manager == null) return _notSet;
    await manager.delete(name);
    return null;
  }

  static bool _inLibrary(ModCheckInput input, String name) {
    if (name.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
    return Directory(p.join(input.libraryRoot, name)).existsSync();
  }

  /// Queues a fresh download in place of the mod, the way an update does,
  /// and waits for it.
  Future<String?> _downloadAgain(ModCheckInput input, String name) async {
    if (!_inLibrary(input, name)) return _changed;
    final key = input.game.key;
    final id = _modIdOf(key, name);
    if (id == null) return 'Not installed from the marketplace';

    final List<GameBananaFile> files;
    try {
      files = await client.files(id);
    } on Exception catch (e) {
      return 'GameBanana did not answer: $e';
    }
    final (file, problem) = await _archiveFor(key, name, files);
    if (file == null) return problem;

    final mod = GameBananaMod.installed(id, name);
    if (!queue.enqueue(mod, file, key, replaces: name)) {
      return 'Already being downloaded';
    }
    return _outcomeOf(id, key);
  }

  int? _modIdOf(String key, String name) {
    if (name.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
    for (final MapEntry(key: id, value: installed)
        in config.marketplaceInstalls(key).entries) {
      if (installed == name) return int.tryParse(id);
    }
    return null;
  }

  /// The archive [name] came from, else the only one there is, or the reason
  /// there is none to take.
  Future<(GameBananaFile?, String?)> _archiveFor(
    String key,
    String name,
    List<GameBananaFile> files,
  ) async {
    if (name.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
    final recorded = await _archiveInIsolate(hashes.fileOf(key), key, name);
    final archives = [
      for (final file in files)
        if (ArchiveService.isArchiveFile(file.name)) file,
    ];
    if (archives.isEmpty) return (null, 'GameBanana has no download for it');

    final file =
        archives.where((file) => file.name == recorded).firstOrNull ??
        (archives.length == 1 ? archives.single : null);
    if (file == null) {
      return (
        null,
        'Several files on GameBanana, reinstall it from the marketplace',
      );
    }
    if (file.isScanClean) return (file, null);
    return (
      null,
      'GameBanana flagged this file, reinstall it from the marketplace',
    );
  }

  /// Why the download of [modId] failed, null once it is installed.
  Future<String?> _outcomeOf(int modId, String key) async {
    if (modId <= 0) throw ArgumentError.value(modId, 'modId');
    final outcome = Completer<String?>();
    void look() {
      final job = queue.jobFor(modId, key);
      if (outcome.isCompleted || (job != null && !job.isFinished)) return;
      outcome.complete(job == null ? 'The download was removed' : job.error);
    }

    queue.addListener(look);
    try {
      look();
      return await outcome.future;
    } finally {
      queue.removeListener(look);
    }
  }

  static Future<String?> _archiveInIsolate(
    String path,
    String key,
    String name,
  ) => Isolate.run(() {
    try {
      return LibraryRecords.readSync(path, key).mods[name]?.archive;
    } on Exception {
      return null;
    }
  });

  static Future<String?> _copiesInIsolate(
    ModCheckInput input,
    IntegrityFinding finding,
    FindingAction action,
  ) => Isolate.run(() => _repairCopies(input, finding, action));
}

/// Whether the game still has the problem the user was shown.
Future<bool> _stillFound(ModCheckInput input, IntegrityFinding finding) async {
  final name = finding.subject;
  if (name.isEmpty) throw ArgumentError.value(name, 'finding', 'has no mod');
  for (final now in await checkInstalledMod(input, name, deep: false)) {
    if (now.id == finding.id && now.text == finding.text) return true;
  }
  return false;
}

/// Puts files of one mod back into the game, or takes leftovers out of it.
Future<String?> _repairCopies(
  ModCheckInput input,
  IntegrityFinding finding,
  FindingAction action,
) async {
  // Without the game around it this would build a folder tree no game reads.
  final parent = p.dirname(p.normalize(input.gameTarget));
  if (!Directory(parent).existsSync()) return 'Folder $parent is missing';
  final name = finding.subject;
  final copies = gameCopiesOf(input, name);
  if (copies == null) return _changed;

  if (action == FindingAction.removeLeftover) {
    if (!await _stillFound(input, finding)) return _changed;
    for (final MapEntry(key: folder, value: files)
        in copies.leftovers.entries) {
      _checkInside(input, folder);
      NteModInstaller.removeFiles(folder, files);
    }
    return null;
  }

  if (!input.enabled.contains(name)) return _changed;
  final overwrite = action == FindingAction.copyFromLibrary;
  final found = await compareCopies(copies, deep: overwrite);
  final targets = [...found.missing, if (overwrite) ...found.differing];
  if (targets.isEmpty) return _changed;
  for (final target in targets) {
    _checkInside(input, target);
    _copyInto(copies.files[target]!, target);
  }
  return null;
}

void _checkInside(ModCheckInput input, String path) {
  final root = input.gameRoot;
  if (root == null) throw StateError('no game folder');
  if (!p.isWithin(root, path)) throw StateError('$path is outside $root');
}

/// Copies next to [target] first, so a full disk or a crash never leaves half
/// a file under the name the game loads.
void _copyInto(String source, String target) {
  if (source.isEmpty || target.isEmpty) throw ArgumentError('empty path');
  Directory(p.dirname(target)).createSync(recursive: true);
  final part = File('$target.modlinq-part');
  try {
    final _ = File(source).copySync(part.path);
    final _ = part.renameSync(target);
  } on FileSystemException {
    if (part.existsSync()) part.deleteSync();
    rethrow;
  }
}
