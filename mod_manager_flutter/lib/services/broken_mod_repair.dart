import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'app_log.dart';
import 'broken_mods.dart';
import 'config_service.dart';
import 'gamebanana_client.dart';
import 'marketplace_installer.dart';
import 'marketplace_queue.dart';
import 'platform_service.dart';

/// What one repair run did.
@immutable
class BrokenModRepairResult {
  /// Reinstalls added to the queue.
  final int queued;

  /// Split parts moved into the backup.
  final int movedParts;

  /// One line per mod that was left as it was, with the reason.
  final List<String> failed;

  const BrokenModRepairResult({
    required this.queued,
    required this.movedParts,
    required this.failed,
  });
}

/// Puts back the mods the old archive import broke.
///
/// Per broken mod: its split parts go into the backup and out of the game,
/// then a fresh download replaces the mod in place, keeping its name, tag,
/// preview and active state. Nothing is deleted.
class BrokenModRepair {
  final ConfigService config;
  final GameBananaClient client;
  final MarketplaceQueue queue;
  final PlatformService platform;

  const BrokenModRepair({
    required this.config,
    required this.client,
    required this.queue,
    required this.platform,
  });

  /// Repairs what [scan] found in [gameKey]'s library, which must be the
  /// selected game: the reinstall imports into the selected game's library.
  Future<BrokenModRepairResult> run(
    String gameKey,
    BrokenModScan scan,
    String backupDir,
  ) async {
    if (!ConfigService.xxmiGames.contains(gameKey)) {
      throw ArgumentError.value(gameKey, 'gameKey', 'not an XXMI game');
    }
    if (backupDir.isEmpty) throw ArgumentError.value(backupDir, 'backupDir');
    final library = config.xxmiModsPathOf(gameKey);
    if (library == null || library.isEmpty) {
      throw StateError('Set the mods folder in settings first');
    }
    _checkSelected(gameKey);

    var queued = 0;
    var moved = 0;
    final failed = <String>[];
    for (final mod in scan.mods) {
      final job = queue.jobFor(mod.modId, gameKey);
      if (job != null && !job.isFinished) continue;

      final file = await _newestFile(mod);
      if (file == null) {
        failed.add('${mod.name}: no download found');
        continue;
      }
      _checkSelected(gameKey);

      final (count, error) = await _backUpParts(
        mod,
        library,
        gameKey,
        backupDir,
      );
      moved += count;
      if (error != null) {
        failed.add('${mod.name}: $error');
        continue;
      }
      if (queue.enqueue(_storeMod(mod), file, gameKey, replaces: mod.name)) {
        queued++;
      }
    }

    if (queued + failed.length > scan.mods.length) {
      throw StateError('repair counted more mods than it was given');
    }
    AppLog.info(
      'Broken mod repair for $gameKey: $queued queued, $moved parts backed up',
      details: failed.join('\n'),
    );
    return BrokenModRepairResult(
      queued: queued,
      movedParts: moved,
      failed: failed,
    );
  }

  void _checkSelected(String gameKey) {
    if (gameKey.isEmpty) throw ArgumentError.value(gameKey, 'gameKey');
    if (config.currentGame != gameKey) {
      throw StateError('Switch to $gameKey to repair its mods');
    }
  }

  Future<GameBananaFile?> _newestFile(BrokenMod mod) async {
    if (mod.modId <= 0) throw ArgumentError.value(mod.modId, 'modId');
    try {
      final files = await client.files(mod.modId);
      final file = MarketplaceInstaller.newestFile(files);
      if (file == null) {
        AppLog.warn('No archive on GameBanana for ${mod.name}');
      } else {
        AppLog.info(
          'Reinstalling ${mod.name} from ${file.name}, '
          'newest of ${files.length} files',
        );
      }
      return file;
    } catch (e) {
      AppLog.warn('Could not list the files of ${mod.name}: $e');
      return null;
    }
  }

  /// Moves [mod]'s parts into the backup and out of the game. Stops at the
  /// first part that does not move, so the mod is not reinstalled half done.
  Future<(int, String?)> _backUpParts(
    BrokenMod mod,
    String library,
    String gameKey,
    String backupDir,
  ) async {
    if (library.isEmpty) throw ArgumentError.value(library, 'library');
    var moved = 0;
    for (final part in mod.parts) {
      if (!p.isWithin(library, p.join(library, part))) {
        return (moved, 'part "$part" is outside the library');
      }
      try {
        await BrokenMods.moveToBackup(p.join(library, part), backupDir);
      } catch (e) {
        AppLog.warn('Could not back up "$part": $e');
        return (moved, 'could not back up "$part"');
      }
      moved++;
      config.libraryHashes?.forGame(gameKey).forgetMod(part);
      await _unlink(part, gameKey);
    }
    if (moved != mod.parts.length) throw StateError('parts left behind');
    return (moved, null);
  }

  /// Takes [part] out of the game's Mods folder and the active list.
  Future<void> _unlink(String part, String gameKey) async {
    if (part.isEmpty) throw ArgumentError.value(part, 'part');
    final links = config.xxmiSaveModsPathOf(gameKey);
    if (links != null && links.isNotEmpty) {
      final link = p.join(links, part);
      if (await platform.isModLink(link) &&
          !await platform.removeModLink(link)) {
        AppLog.warn('Could not remove the link of "$part"');
      }
    }
    // The active list follows the selected game. After a switch mid-run the
    // next load of this game drops the name, its link being gone.
    if (config.currentGame != gameKey) return;
    if (config.activeMods.contains(part) &&
        !await config.removeActiveMod(part)) {
      AppLog.warn('Could not take "$part" off the active list');
    }
  }

  static GameBananaMod _storeMod(BrokenMod mod) {
    if (mod.modId <= 0) throw ArgumentError.value(mod.modId, 'modId');
    if (mod.name.isEmpty) throw ArgumentError.value(mod.name, 'name');
    return GameBananaMod(
      id: mod.modId,
      name: mod.name,
      author: '',
      profileUrl: 'https://gamebanana.com/mods/${mod.modId}',
      hasFiles: true,
    );
  }
}
