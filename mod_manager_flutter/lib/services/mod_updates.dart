import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../games/game_registry.dart';
import '../models/game_type.dart';
import 'app_log.dart';
import 'broken_mods.dart';
import 'config_service.dart';
import 'gamebanana_client.dart';
import 'marketplace_installer.dart';

/// A marketplace mod in the library. [installedAt] is null for one installed
/// before that was recorded.
typedef InstalledMod = ({
  int id,
  String name,
  String dir,
  DateTime? installedAt,
});

/// Newer uploads of one installed marketplace mod.
@immutable
class ModUpdate {
  final int modId;

  /// Library name.
  final String name;

  /// What there is to install, newest first. More than one means variants,
  /// and which of them the user has is not recorded, so the UI has to ask.
  final List<GameBananaFile> files;

  const ModUpdate({
    required this.modId,
    required this.name,
    required this.files,
  });

  GameBananaFile get newest => files.first;

  /// The mod as the install queue wants it.
  GameBananaMod get mod => GameBananaMod(
    id: modId,
    name: name,
    author: '',
    profileUrl: 'https://gamebanana.com/mods/$modId',
    hasFiles: true,
  );
}

/// What GameBanana said about the installed mods.
@immutable
class ModUpdateAnswer {
  /// Files newer than the install by GameBanana id, flagged ones included,
  /// for every mod that got an answer.
  final Map<int, List<GameBananaFile>> files;

  /// False when GameBanana was out of reach and the rest was not asked.
  final bool reached;

  /// Mods that got no answer and why, for the log.
  final List<String> problems;

  const ModUpdateAnswer({
    required this.files,
    required this.reached,
    required this.problems,
  });
}

/// Asks GameBanana which installed mods have a newer upload.
class ModUpdateCheck {
  const ModUpdateCheck();

  /// Requests at a time: one per mod, and GameBanana is a free API.
  static const int _parallel = 6;

  static const Duration requestTimeout = Duration(seconds: 20);

  /// Files the user or the app changes after the install, so their age says
  /// nothing about it.
  static const Set<String> _editedLater = {
    '.ini',
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.gif',
    '.bmp',
  };

  /// The marketplace mods of [gameKey] that are tied to a library folder.
  static List<InstalledMod> installedIn(ConfigService config, String gameKey) {
    final game = GameRegistry.of(GameTypeX.fromKey(gameKey));
    if (game.key != gameKey) throw ArgumentError.value(gameKey, 'gameKey');
    final library = game.libraryPath(config);
    if (library == null || library.isEmpty) return const [];

    final times = config.marketplaceInstallTimes(gameKey);
    return [
      for (final MapEntry(key: id, value: name)
          in config.marketplaceInstalls(gameKey).entries)
        if (int.tryParse(id) case final modId?)
          if (name != null && name.isNotEmpty)
            (
              id: modId,
              name: name,
              dir: p.join(library, name),
              installedAt: times[id],
            ),
    ];
  }

  /// [ask] in an isolate of its own.
  Future<ModUpdateAnswer> run(List<InstalledMod> mods) => Isolate.run(() async {
    final client = GameBananaClient();
    try {
      return await ask(client, mods);
    } finally {
      client.close();
    }
  });

  static Future<ModUpdateAnswer> ask(
    GameBananaClient client,
    List<InstalledMod> mods, {
    Duration timeout = requestTimeout,
  }) async {
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
    final files = <int, List<GameBananaFile>>{};
    final problems = <String>[];
    var reached = true;

    for (var start = 0; start < mods.length && reached; start += _parallel) {
      final batch = mods.skip(start).take(_parallel).toList();
      final answers = await Future.wait([
        for (final mod in batch) _newerThanInstalled(client, mod, timeout),
      ]);
      for (final (index, (found, error)) in answers.indexed) {
        if (found != null) files[batch[index].id] = found;
        if (error == null) continue;
        problems.add('${batch[index].name}: $error');
        if (_isOffline(error)) reached = false;
      }
    }
    return ModUpdateAnswer(files: files, reached: reached, problems: problems);
  }

  /// No connection, or a server that turns everyone away for now.
  static bool _isOffline(Object error) =>
      error is SocketException ||
      error is TlsException ||
      error is TimeoutException ||
      (error is GameBananaStatusException &&
          (error.status == 429 || error.status == 503));

  /// The files of [mod] uploaded since its install, or why there is no
  /// answer. Neither for a mod whose folder is gone.
  static Future<(List<GameBananaFile>?, Object?)> _newerThanInstalled(
    GameBananaClient client,
    InstalledMod mod,
    Duration timeout,
  ) async {
    try {
      final installed = _installTimeOf(mod);
      if (installed == null) return (null, null);
      final files = await client.files(mod.id).timeout(timeout);
      return (MarketplaceInstaller.newerFiles(files, installed), null);
    } on GameBananaStatusException catch (e) {
      // A mod that was taken down answers with this or with an empty page.
      return e.status == 404 ? (const <GameBananaFile>[], null) : (null, e);
    } catch (e) {
      return (null, e);
    }
  }

  /// When [mod] was installed, going by its newest file when that was not
  /// recorded. Null when there is nothing to go by.
  static DateTime? _installTimeOf(InstalledMod mod) {
    final dir = Directory(mod.dir);
    if (!dir.existsSync()) return null;
    if (mod.installedAt case final recorded?) return recorded;

    DateTime? newest;
    final entries = dir.listSync(recursive: true, followLinks: false);
    for (final entity in entries.take(BrokenMods.maxWalkEntries)) {
      final extension = p.extension(entity.path).toLowerCase();
      if (entity is! File || _editedLater.contains(extension)) continue;
      final stat = entity.statSync();
      // Windows keeps the author's file date when copying, and has the time
      // of the copy itself here.
      final copied = Platform.isWindows ? stat.changed : stat.modified;
      if (newest == null || copied.isAfter(newest)) newest = copied;
    }
    return newest;
  }
}

/// The last update check of one game, as it is kept between starts.
@immutable
class ModUpdateRecord {
  /// When GameBanana last answered for every mod, null when it never did.
  final DateTime? checkedAt;

  /// Newer files by GameBanana id, for mods that have any.
  final Map<int, List<GameBananaFile>> files;

  const ModUpdateRecord({this.checkedAt, this.files = const {}});

  /// The record of [gameKey]. One that cannot be read counts as none: the
  /// next check writes it anew.
  static ModUpdateRecord read(ConfigService config, String gameKey) {
    final json = config.modUpdatesOf(gameKey);
    if (json == null) return const ModUpdateRecord();
    try {
      final record = jsonDecode(json) as Map<String, dynamic>;
      final files = record['files'] as Map<String, dynamic>;
      return ModUpdateRecord(
        checkedAt: DateTime.fromMillisecondsSinceEpoch(
          record['checkedAt'] as int? ?? 0,
        ),
        files: {
          for (final MapEntry(key: id, value: stored) in files.entries)
            int.parse(id): [
              for (final file in stored as List)
                GameBananaFile.fromStored(file as Map<String, dynamic>),
            ],
        },
      );
    } catch (e) {
      AppLog.warn('Unreadable update check of $gameKey: $e');
      return const ModUpdateRecord();
    }
  }

  Future<bool> write(ConfigService config, String gameKey) =>
      config.setModUpdatesOf(
        gameKey,
        jsonEncode({
          'checkedAt': checkedAt?.millisecondsSinceEpoch,
          'files': {
            for (final MapEntry(key: id, value: found) in files.entries)
              '$id': [for (final file in found) file.toStored()],
          },
        }),
      );

  /// This record after [answer] about [mods], given at [now]. A mod that got
  /// no answer keeps what was known.
  ModUpdateRecord updatedWith(
    ModUpdateAnswer answer,
    List<InstalledMod> mods,
    DateTime now,
  ) => ModUpdateRecord(
    checkedAt: answer.reached ? now : checkedAt,
    files: {
      for (final mod in mods)
        if (answer.files[mod.id] ?? files[mod.id] case final found?)
          if (found.isNotEmpty) mod.id: found,
    },
  );

  /// The updates of [mods] by library name, without files GameBanana flagged
  /// and without what was installed since the check.
  Map<String, ModUpdate> updatesFor(List<InstalledMod> mods) {
    final updates = <String, ModUpdate>{};
    for (final mod in mods) {
      final since = mod.installedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final newer = [
        for (final file in MarketplaceInstaller.newerFiles(
          files[mod.id] ?? const [],
          since,
        ))
          if (file.isScanClean) file,
      ]..sort((a, b) => b.addedAt!.compareTo(a.addedAt!));
      if (newer.isEmpty) continue;
      updates[mod.name] = ModUpdate(
        modId: mod.id,
        name: mod.name,
        files: newer,
      );
    }
    return updates;
  }
}
