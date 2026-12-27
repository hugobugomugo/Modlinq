import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../games/deadlock/deadlock_manager.dart';
import '../games/game_registry.dart';
import '../games/silver_palace/silver_palace_manager.dart';
import '../models/game_type.dart';
import '../models/nte_mod.dart';
import '../utils/game_roster.dart';
import '../utils/mod_name.dart';
import '../utils/path_helper.dart';
import 'api_service.dart';
import 'app_log.dart';
import 'archive_service.dart';
import 'broken_mods.dart';
import 'config_service.dart';
import 'file_download.dart';
import 'gamebanana_client.dart';
import 'marketplace_queue.dart';
import 'serial_section.dart';
import 'nte_mod_manager.dart';
import 'nte_mods_adapter.dart';

/// Downloads and installs one marketplace mod.
///
/// Deliberately free of any widget or BuildContext: installs used to live in
/// the marketplace screen's state, so leaving the tab disposed them and killed
/// the download. Everything the install needs is decided before it starts.
class MarketplaceInstaller {
  final http.Client _client;

  /// Downloads run side by side, the unpack into the library does not: two
  /// imports at once could pick the same folder name and both write config.
  final SerialSection _unpack = SerialSection();

  MarketplaceInstaller({http.Client? client})
    : _client = client ?? http.Client();

  /// Runs [job] and returns the name the mod ended up with in the library.
  Future<String> install(
    MarketplaceJob job,
    void Function(double progress) onProgress,
  ) async {
    final started = DateTime.now();
    AppLog.info('Installing "${job.mod.name}" for ${job.gameKey}');

    // Removed whatever happens: the system temp is RAM on most Linux setups,
    // and an update run used to leave every archive behind in it.
    final temp = await Directory.systemTemp.createTemp('modlinq-marketplace');
    try {
      final archive = await _download(job.file, temp, onProgress);
      await _unpack.enter();
      try {
        return await _importDownloaded(job, archive, started);
      } finally {
        _unpack.leave();
      }
    } finally {
      await temp.delete(recursive: true).catchError((_) => temp);
    }
  }

  Future<String> _importDownloaded(
    MarketplaceJob job,
    File archive,
    DateTime started,
  ) async {
    if (!archive.existsSync()) {
      throw StateError('download is gone: ${archive.path}');
    }
    if (job.gameKey.isEmpty) throw ArgumentError.value(job.gameKey, 'gameKey');

    final config = await ApiService.getConfigService();
    final game = GameTypeX.fromKey(job.gameKey);

    final replaces = job.replaces;
    final installedName = replaces == null
        ? await _importArchive(
            archive,
            game,
            config,
            ModName.sanitize(job.mod.name),
          )
        : !game.usesPakMods
        ? await _replaceXxmi(archive, game, config, replaces)
        : await replaceInLibrary(
            _fileManagerFor(game, config) ??
                (throw StateError('Set the game folder in settings first')),
            archive.path,
            replaces,
          );

    await config.setMarketplaceInstalled(
      job.gameKey,
      job.mod.id,
      true,
      name: installedName,
    );
    config.libraryHashes
        ?.forGame(job.gameKey)
        .setArchive(installedName, job.file.name);

    // An update keeps the category and preview the user already has.
    if (replaces == null) {
      await _applyCategory(job.mod, installedName, game, config);
      await _savePreview(job.mod, installedName, game, config);
    }

    AppLog.info(
      'Installed "$installedName" in '
      '${DateTime.now().difference(started).inMilliseconds} ms',
    );

    return installedName;
  }

  /// Downloads [file] into [dir] in an isolate of its own (see
  /// [downloadFile]) and checks the md5 GameBanana publishes, so a truncated
  /// download fails here instead of producing a broken mod folder.
  Future<File> _download(
    GameBananaFile file,
    Directory dir,
    void Function(double) onProgress,
  ) async {
    // The name comes from GameBanana; it must not climb out of the folder.
    final path = p.join(dir.path, p.basename(file.name));
    final progress = ReceivePort();
    progress.listen((value) => onProgress(value as double));

    try {
      final digest = await _fetch(file.downloadUrl, path, progress.sendPort);

      final expected = file.md5;
      if (expected != null &&
          expected.isNotEmpty &&
          digest.toLowerCase() != expected.toLowerCase()) {
        throw StateError('Checksum mismatch, install aborted');
      }
    } finally {
      progress.close();
    }

    return File(path);
  }

  /// Downloads and hashes in a fresh isolate. Static and fed only strings and
  /// a port, so the closure cannot drag anything unsendable along.
  static Future<String> _fetch(String url, String path, SendPort port) =>
      Isolate.run(() async {
        // One message per whole percent: a covered window reads them about
        // once a second, and the result queues behind them.
        var percent = -1;
        await downloadFile(url, path, (value) {
          final now = (value * 100).floor();
          if (now == percent) return;
          percent = now;
          port.send(value);
        });
        return '${await md5.bind(File(path).openRead()).first}';
      });

  /// Puts a newer download of an installed mod in place of the old files.
  ///
  /// The library name stays, and with it everything keyed by it: Deadlock's
  /// load-order slot, the category, the favourite. An enabled mod is copied
  /// into the game again.
  static Future<String> replaceInLibrary(
    FileModManager manager,
    String archivePath,
    String name,
  ) async {
    final mods = manager.listMods();
    final current = mods.where((mod) => mod.name == name).firstOrNull;
    if (current == null) {
      throw StateError('"$name" is no longer in the library');
    }

    final skipped = <String, String>{};
    final imported = await manager.import(
      [archivePath],
      skipped: skipped,
      nameOverride: ModName.unique(
        '$name (update)',
        mods.map((mod) => mod.name).toSet(),
      ),
    );
    if (imported.isEmpty) {
      throw StateError(skipped.values.firstOrNull ?? 'Nothing imported');
    }
    final fresh = imported.first.name;

    // The pak installer (NTE, Silver Palace) skips a mod whose files are
    // already in the game, so its old copy has to go first. Deadlock copies
    // into the same slot again on enable, and disabling it there would give
    // that slot away.
    if (current.enabled && manager.gameType != GameType.deadlock) {
      try {
        _throwOnFailure(await manager.setEnabled(name, false));
      } catch (_) {
        manager.library.deleteMod(fresh);
        rethrow;
      }
    }

    manager.library.replaceMod(name, fresh);

    if (current.enabled) {
      _throwOnFailure(await manager.setEnabled(name, true));
    }

    return name;
  }

  /// Puts a fresh download of an XXMI mod in place of its library folder.
  ///
  /// The folder keeps its name, so its link in the game's Mods folder, its
  /// tag and its preview stay. The old files go to the backup.
  Future<String> _replaceXxmi(
    File archive,
    GameType game,
    ConfigService config,
    String name,
  ) async {
    if (game.usesPakMods) throw ArgumentError.value(game, 'game');
    checkTargetGame(game, config);
    final library = config.xxmiModsPathOf(game.key);
    if (library == null || library.isEmpty) {
      throw StateError('Set the mods folder in settings first');
    }
    if (!Directory(p.join(library, name)).existsSync()) {
      throw StateError('"$name" is no longer in the library');
    }

    final folder = await _unpackForReplace(archive, name);
    final modManager = await ApiService.getModManagerService();
    final staged = stageForLibrary(
      [folder],
      name,
      (await modManager.scanMods()).toSet(),
    );
    checkTargetGame(game, config);
    final (imported, _) = await modManager.importMods(staged);
    final fresh = p.basename(staged.single);
    if (fresh == name || imported.length != 1 || imported.single != fresh) {
      throw StateError('Could not import the new files of "$name"');
    }

    final backup = BrokenMods.backupDir(
      PathHelper.getAppDataPath(),
      game.key,
      DateTime.now(),
    );
    final kept = await replaceXxmiFolder(library, name, fresh, backup);
    config.libraryHashes?.forGame(game.key)
      ?..forgetMod(fresh)
      ..recordMod(p.join(library, name));
    AppLog.info('Replaced "$name", old files in $kept');
    return name;
  }

  /// Unpacks [archive] next to it and returns the one folder that stands in
  /// for library mod [name].
  ///
  /// Any further folder would land as a second copy of a sibling already in
  /// the library, so only the first is used, and only when it has an ini:
  /// without one the reinstall would leave the mod as broken as before.
  static Future<String> _unpackForReplace(File archive, String name) async {
    if (!archive.existsSync()) throw StateError('download is gone');
    if (name.isEmpty) throw ArgumentError.value(name, 'name');

    final extraction = await ArchiveService.extractArchive(
      archiveFile: archive,
      destinationDir: Directory(p.join(archive.parent.path, 'unpacked'))
        ..createSync(),
    );
    if (!extraction.success) {
      throw StateError(extraction.error ?? 'Archive format not supported');
    }
    final folders = extraction.extractedFolders ?? const [];
    if (folders.isEmpty) throw StateError('The archive held no mod folder');
    if (folders.length > 1) {
      AppLog.warn(
        'Reinstall of "$name" leaves out '
        '${folders.skip(1).map(p.basename).join(', ')}',
      );
    }

    if (await BrokenMods.hasIni(folders.first, BrokenMods.maxWalkEntries) !=
        true) {
      throw StateError('The new download of "$name" has no ini either');
    }
    return folders.first;
  }

  /// Moves the files of library folder [fresh] into [name] and the old files
  /// of [name] into [backupDir]. Returns where the old files are.
  ///
  /// The folder [name] itself never moves: a mods reload that lists the
  /// library meanwhile still finds it and keeps its link and tag. On a
  /// failure everything moved so far goes back, and nothing is deleted.
  static Future<String> replaceXxmiFolder(
    String library,
    String name,
    String fresh,
    String backupDir,
  ) async {
    final current = Directory(p.join(library, name));
    final incoming = Directory(p.join(library, fresh));
    if (!current.existsSync()) {
      throw StateError('"$name" is no longer in the library');
    }
    if (name == fresh || !incoming.existsSync()) {
      throw ArgumentError.value(fresh, 'fresh');
    }

    final stamp = DateTime.now().microsecondsSinceEpoch;
    final root = Directory(p.join(library, '.modlinq-replaced-$stamp'));
    if (root.existsSync()) throw StateError('${root.path} is already there');
    final aside = Directory(p.join(root.path, name))
      ..createSync(recursive: true);
    try {
      _moveEntries(current.path, aside.path);
      try {
        _moveEntries(incoming.path, current.path);
      } catch (_) {
        _moveEntries(aside.path, current.path);
        rethrow;
      }
    } catch (e) {
      throw StateError(
        'Could not swap in the new files of "$name", they stay in "$fresh" '
        '(old files in ${current.path} or ${aside.path}): $e',
      );
    }
    _dropIfEmpty(incoming);

    try {
      final kept = await BrokenMods.moveToBackup(aside.path, backupDir);
      _dropIfEmpty(root);
      return kept;
    } catch (e) {
      // Hidden from the library by its leading dot, and nothing is lost.
      AppLog.warn('Old files of "$name" stay in ${aside.path}: $e');
      return aside.path;
    }
  }

  /// Renames every entry of [from] into [to]. On a failure the entries
  /// already moved go back before the error is rethrown.
  static void _moveEntries(String from, String to) {
    if (p.equals(from, to)) throw ArgumentError.value(to, 'to');
    final entries = Directory(from).listSync(followLinks: false);
    if (entries.length > BrokenMods.maxWalkEntries) {
      throw FileSystemException('too many entries to move', from);
    }

    final moved = <FileSystemEntity>[];
    try {
      for (final entity in entries) {
        moved.add(entity.renameSync(p.join(to, p.basename(entity.path))));
      }
    } catch (_) {
      for (final entity in moved.reversed) {
        entity.renameSync(p.join(from, p.basename(entity.path)));
      }
      rethrow;
    }
  }

  /// Removes [dir] if nothing is left in it; anything else stays.
  static void _dropIfEmpty(Directory dir) {
    if (dir.path.isEmpty) throw ArgumentError.value(dir.path, 'dir');
    if (!dir.existsSync()) return;
    try {
      dir.deleteSync();
    } on FileSystemException catch (e) {
      AppLog.warn('Left ${dir.path} in place: $e');
    }
  }

  static void _throwOnFailure(NteApplyResult result) {
    if (result.errors.isNotEmpty) throw StateError(result.errors.values.first);
    if (result.locked.isNotEmpty) {
      throw StateError('The game has the mod open, close it and update again');
    }
  }

  /// Archives uploaded after [installedAt], in GameBanana's order.
  ///
  /// More than one means variants, and which of them the user had is not
  /// recorded, so the caller has to ask.
  static List<GameBananaFile> newerFiles(
    List<GameBananaFile> files,
    DateTime installedAt,
  ) => files
      .where((file) => ArchiveService.isArchiveFile(file.name))
      .where((file) => file.addedAt?.isAfter(installedAt) ?? false)
      .toList();

  /// The newest archive in [files] GameBanana did not flag, picked from what
  /// [newerFiles] keeps, or null when there is none.
  static GameBananaFile? newestFile(List<GameBananaFile> files) {
    GameBananaFile? newest;
    DateTime? newestAt;
    final dated = newerFiles(files, DateTime.fromMillisecondsSinceEpoch(0));
    for (final file in dated) {
      final added = file.addedAt;
      if (added == null || !file.isScanClean) continue;
      if (newestAt != null && !added.isAfter(newestAt)) continue;
      newest = file;
      newestAt = added;
    }
    if ((newest == null) != (newestAt == null)) {
      throw StateError('newest file without a date');
    }
    return newest;
  }

  /// Mods installed from the marketplace that have a newer upload.
  ///
  /// Pak games only: their library keeps each mod's files as they were
  /// downloaded, so the newest file's age is the installed version.
  static Future<
    List<({GameBananaMod mod, List<GameBananaFile> files, String name})>
  >
  findUpdates(GameType game, GameBananaClient client) async {
    final config = await ApiService.getConfigService();
    final manager = _fileManagerFor(game, config);
    if (manager == null) return const [];

    final library = {for (final mod in manager.listMods()) mod.name: mod};
    final installed = [
      for (final MapEntry(key: id, value: name)
          in config.marketplaceInstalls(game.key).entries)
        if (int.tryParse(id) case final modId?)
          if (library[name] case final mod? when mod.files.isNotEmpty)
            (id: modId, mod: mod),
    ];

    final updates =
        <({GameBananaMod mod, List<GameBananaFile> files, String name})>[];

    // A handful at a time: one request per mod, and GameBanana is a free API.
    for (var start = 0; start < installed.length; start += 6) {
      final batch = installed.skip(start).take(6);
      final found = await Future.wait(
        batch.map((entry) async {
          try {
            final installedAt = entry.mod.files
                .map((path) => File(path).lastModifiedSync())
                .reduce((a, b) => a.isAfter(b) ? a : b);
            final files = newerFiles(await client.files(entry.id), installedAt);
            if (files.isEmpty) return null;

            return (
              mod: GameBananaMod(
                id: entry.id,
                name: entry.mod.name,
                author: '',
                profileUrl: 'https://gamebanana.com/mods/${entry.id}',
                hasFiles: true,
              ),
              files: files,
              name: entry.mod.name,
            );
          } catch (e) {
            AppLog.warn('Update check failed for "${entry.mod.name}": $e');
            return null;
          }
        }),
      );
      updates.addAll(found.nonNulls);
    }

    return updates;
  }

  /// Routes the archive to whichever installer the game uses.
  ///
  /// [desiredName] is the marketplace title. Without it the library shows
  /// whatever the uploader called the archive, which is rarely the name on the
  /// store page.
  Future<String> _importArchive(
    File archive,
    GameType game,
    ConfigService config,
    String? desiredName,
  ) async {
    if (game.usesPakMods) {
      final manager = _fileManagerFor(game, config);
      if (manager == null) {
        throw StateError('Set the game folder in settings first');
      }

      final taken = manager.listMods().map((mod) => mod.name).toSet();
      final skipped = <String, String>{};
      final imported = await manager.import(
        [archive.path],
        skipped: skipped,
        nameOverride: desiredName == null
            ? null
            : ModName.unique(desiredName, taken),
      );

      if (imported.isEmpty) {
        throw StateError(skipped.values.firstOrNull ?? 'Nothing imported');
      }

      return imported.first.name;
    }

    // 3DMigoto games: unpack, then hand the folders to the existing importer.
    final extraction = await ArchiveService.extractArchive(
      archiveFile: archive,
    );
    if (!extraction.success) {
      throw StateError(extraction.error ?? 'Archive format not supported');
    }

    final folders = extraction.extractedFolders ?? const [];
    if (folders.isEmpty) throw StateError('The archive held no mod folder');

    final modManager = await ApiService.getModManagerService();

    // The library name *is* the folder name, so the staged folders are named
    // before the import copies them in. Renaming afterwards left the
    // uploader's folder name on the card whenever the rename failed - and the
    // card is where the user looks for the title they clicked on.
    final staged = desiredName == null
        ? folders
        : stageForLibrary(
            folders,
            desiredName,
            (await modManager.scanMods()).toSet(),
          );

    checkTargetGame(game, config);
    final (imported, _) = await modManager.importMods(staged);

    if (imported.isEmpty) throw StateError('Mod was already there');

    return imported.first;
  }

  /// Fails a 3DMigoto job while another game is selected.
  ///
  /// Their library and tags follow the selected game, so a download queued
  /// for one game and finished after a switch landed in the other's library.
  static void checkTargetGame(GameType game, ConfigService config) {
    if (game.usesPakMods) return;
    final selected = config.currentGame;
    if (selected.isEmpty) throw StateError('No game is selected');
    if (selected != game.key) {
      throw StateError(
        'Switch to ${GameRegistry.of(game).displayName} to install this mod',
      );
    }
  }

  /// Renames the staged folders so the import files them under [title].
  ///
  /// Public because this is the whole of the naming rule, and it is worth a
  /// test of its own without a download in front of it.
  ///
  /// An archive holding several mod folders cannot give them all the same
  /// name, so the first takes the title and the rest keep their own name
  /// behind it: "Yamato Skin - Blue" next to "Yamato Skin". [taken] is the
  /// library as it is before this install, which is what stops the title
  /// colliding with a mod that is already there.
  static List<String> stageForLibrary(
    List<String> folders,
    String title,
    Set<String> taken,
  ) {
    // Moved aside rather than renamed in place, so two staged folders cannot
    // collide with each other on the way.
    final staging = Directory(p.join(p.dirname(folders.first), '.modlinq'))
      ..createSync(recursive: true);

    final staged = <String>[];

    for (final (index, folder) in folders.indexed) {
      final original = p.basename(folder);
      final wanted = index == 0 ? title : '$title - $original';
      final name = ModName.unique(ModName.sanitize(wanted) ?? original, taken);
      taken.add(name);

      try {
        staged.add(
          Directory(folder).renameSync(p.join(staging.path, name)).path,
        );
      } catch (e) {
        // Not worth losing an install over: the mod then keeps the folder
        // name the uploader gave it, the way it used to.
        AppLog.warn('Could not stage "$original" as "$name": $e');
        staged.add(folder);
      }
    }

    return staged;
  }

  /// Files the fresh mod under the character GameBanana already tagged it
  /// with.
  ///
  /// The uploader picks that subcategory when submitting, so the library can
  /// group a Mina skin under Mina without guessing from the mod's name.
  Future<void> _applyCategory(
    GameBananaMod mod,
    String installedName,
    GameType game,
    ConfigService config,
  ) async {
    final label = mod.subCategory;
    if (label == null || label.isEmpty) return;

    final id = GameRoster.of(game).idForLabel(label);

    try {
      if (game.usesPakMods) {
        // These take free-form categories, so a hero the roster has not caught
        // up with still groups the mod under its own name.
        await _fileManagerFor(game, config)?.setCategory(
          installedName,
          id ?? label.replaceAll(RegExp(r'[/\\]+'), ' '),
        );
        return;
      }

      // ZZZ and WUWA tag by roster id only; anything else would draw a
      // character card for someone who is not in the game.
      if (id == null) return;
      checkTargetGame(game, config);
      if (!await config.setModCharacterTag(installedName, id)) {
        AppLog.warn('Could not tag "$installedName" as $id');
      }
    } catch (_) {
      // Grouping is cosmetic; an install is not worth failing over it.
    }
  }

  /// Keeps the marketplace thumbnail as the mod's preview image.
  ///
  /// Most archives ship no picture, so a freshly installed mod would show up
  /// as a grey tile even though the store page had artwork.
  Future<void> _savePreview(
    GameBananaMod mod,
    String installedName,
    GameType game,
    ConfigService config,
  ) async {
    // The library card is much larger than a marketplace tile, so the biggest
    // variant is stored locally even though the grid browses with a small one.
    final url = mod.previewUrl ?? mod.thumbnailUrl;
    if (url == null) return;

    try {
      final response = await _client.get(Uri.parse(url));
      if (response.statusCode != 200) return;

      if (game.usesPakMods) {
        _fileManagerFor(game, config)?.setPreviewImage(
          installedName,
          response.bodyBytes,
          extension: p.extension(url).replaceFirst('.', '').toLowerCase(),
        );
        return;
      }

      // ZZZ and WW read a user image from the app's mod-images folder, which
      // takes priority over whatever the archive contained.
      final target = File(
        p.join(PathHelper.getModImagesPath(), '$installedName.png'),
      );
      target.parent.createSync(recursive: true);
      await target.writeAsBytes(response.bodyBytes, flush: true);
    } catch (_) {
      // A missing preview is cosmetic; never fail an install over it.
    }
  }

  static FileModManager? _fileManagerFor(GameType game, ConfigService config) =>
      switch (game) {
        GameType.deadlock => DeadlockModManager.fromConfig(config),
        GameType.nte => NteModManager.fromConfig(config),
        GameType.silverPalace => SilverPalaceModManager.fromConfig(config),
        _ => null,
      };
}
