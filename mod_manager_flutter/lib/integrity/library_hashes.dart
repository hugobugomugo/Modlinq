import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../models/game_type.dart';
import '../packs/pack_contents.dart';
import '../packs/pack_manifest.dart';
import '../services/app_log.dart';
import '../utils/path_helper.dart';
import 'file_scan.dart';

/// Most changes one write of a game's records takes.
const int _maxBatch = 10000;

/// How often a write is put off because more changes keep coming.
const int _maxSettles = 60;

/// What a library mod's files looked like when Modlinq last touched them.
class ModRecord {
  final List<PackFile> files;

  /// The GameBanana file the mod came from, when it came from there.
  final String? archive;

  const ModRecord({required this.files, this.archive});
}

/// The records of one game's library, kept in `<key>.json`.
class LibraryRecords {
  static const int _formatVersion = 1;

  final String key;

  /// The folder the records were made in. They say nothing about another one.
  final String? root;
  final Map<String, ModRecord> mods;

  const LibraryRecords({required this.key, this.root, this.mods = const {}});

  LibraryRecords _with(Map<String, ModRecord> mods, {String? root}) =>
      LibraryRecords(key: key, root: root ?? this.root, mods: mods);

  String encode() => jsonEncode({
    'version': _formatVersion,
    'key': key,
    'root': root,
    'mods': {
      for (final MapEntry(key: name, value: record) in mods.entries)
        name: {
          'files': record.files,
          if (record.archive != null) 'archive': record.archive,
        },
    },
  });

  /// Reads the records of [key], throwing [FormatException] on anything
  /// malformed: a repair goes by these names and paths.
  static LibraryRecords decode(String json, String key) {
    final Object? data = jsonDecode(json);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('records are not an object');
    }
    if (data['version'] != _formatVersion || data['key'] != key) {
      throw FormatException('not the records of $key');
    }
    final root = data['root'];
    final mods = data['mods'];
    if (root is! String || mods is! Map<String, dynamic>) {
      throw const FormatException('records without a folder or mods');
    }
    if (mods.length > maxModsPerLibrary) {
      throw const FormatException('too many mods recorded');
    }
    return LibraryRecords(
      key: key,
      root: root,
      mods: {
        for (final MapEntry(key: name, :value) in mods.entries)
          name: _decodeMod(name, value),
      },
    );
  }

  static ModRecord _decodeMod(String name, Object? value) {
    if (!_isFolderName(name)) throw FormatException('bad mod name "$name"');
    if (value is! Map<String, dynamic>) {
      throw FormatException('record of "$name" is not an object');
    }
    final archive = value['archive'];
    if (archive is! String?) throw FormatException('bad archive of "$name"');
    return ModRecord(
      files: PackFile.decodeList(value['files'], maxFilesPerMod),
      archive: archive,
    );
  }

  /// The records stored at [path], empty ones when there are none yet.
  static LibraryRecords readSync(String path, String key) {
    if (path.isEmpty) throw ArgumentError.value(path, 'path', 'empty');
    final file = File(path);
    if (!file.existsSync()) return LibraryRecords(key: key);
    return decode(file.readAsStringSync(), key);
  }
}

bool _isFolderName(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !name.contains('/') &&
    !name.contains(r'\');

/// Keeps the file records of every game's mod library.
///
/// Changes to one game's records are applied in the order they were asked
/// for, in an isolate. A change that fails is logged and answers false.
class LibraryHashStore {
  final String root;

  /// How long no further change may come in before files are read. Windows
  /// refuses to rename a folder while one of its files is open, and an update
  /// renames the folder it has imported a moment before.
  final Duration settle;

  /// The batch still taking changes, and the last one started, per game.
  final Map<String, _Batch> _open = {};
  final Map<String, Future<List<bool>>> _last = {};

  LibraryHashStore(this.root, {this.settle = Duration.zero}) {
    if (root.isEmpty) throw ArgumentError.value(root, 'root', 'empty');
  }

  static String defaultRoot() =>
      p.join(PathHelper.getAppDataPath(), 'library-hashes');

  String fileOf(String gameKey) {
    if (!packKeys.contains(gameKey)) {
      throw ArgumentError.value(gameKey, 'gameKey', 'not a game');
    }
    return p.join(root, '$gameKey.json');
  }

  LibraryHashes forGame(String gameKey) => LibraryHashes._(this, gameKey);

  /// Hashes the mod in [modDir] and stores that as its record. Drops the
  /// record when the folder is gone by then.
  Future<bool> recordMod(String gameKey, String modDir) =>
      _submit(gameKey, _RecordMod(modDir));

  /// Takes over one recorded file that Modlinq has rewritten.
  Future<bool> rehashFile(String gameKey, String modDir, String path) =>
      _submit(gameKey, _RehashFile(modDir, path));

  Future<bool> renameMod(String gameKey, String oldName, String newName) =>
      _submit(gameKey, _RenameMod(oldName, newName));

  Future<bool> forgetMod(String gameKey, String name) =>
      _submit(gameKey, _ForgetMod(name));

  Future<bool> setArchive(String gameKey, String name, String archive) =>
      _submit(gameKey, _SetArchive(name, archive));

  /// Adds records for mods that had none. With [replaceAll] everything
  /// recorded before is dropped first, readable or not.
  Future<bool> mergeBaselines(
    String gameKey,
    String libraryRoot,
    Map<String, ModRecord> baselines, {
    required bool replaceAll,
  }) => _submit(gameKey, _AddBaselines(libraryRoot, baselines, replaceAll));

  Future<bool> deleteGame(String gameKey) =>
      _submit(gameKey, const _AddBaselines('', {}, true));

  /// Completes once every change asked for so far is written.
  Future<void> idle(String gameKey) async {
    final _ = await _last[gameKey];
  }

  Future<bool> _submit(String gameKey, _Edit edit) async {
    if (!packKeys.contains(gameKey)) {
      AppLog.warn('No file records for "$gameKey"');
      return false;
    }
    final batch = _open[gameKey] ?? _start(gameKey);
    final index = batch.edits.length;
    if (index >= _maxBatch) {
      AppLog.warn('Too many changes to the file records of $gameKey');
      return false;
    }
    batch.edits.add(edit);
    return (await batch.done)[index];
  }

  _Batch _start(String gameKey) {
    final batch = _Batch();
    _open[gameKey] = batch;
    _last[gameKey] = batch.done = _run(gameKey, batch, _last[gameKey]);
    return batch;
  }

  Future<List<bool>> _run(
    String gameKey,
    _Batch batch,
    Future<void>? before,
  ) async {
    await before;
    await _settled(batch);
    final _ = _open.remove(gameKey);
    final edits = batch.edits;
    try {
      final errors = await _applyInIsolate(fileOf(gameKey), gameKey, edits);
      if (errors.length != edits.length) throw StateError('changes were lost');
      final failed = errors.nonNulls;
      if (failed.isNotEmpty) {
        AppLog.warn(
          'File records of $gameKey: ${failed.length} of ${edits.length} '
          'changes failed',
          details: failed.take(20).join('\n'),
        );
      }
      return [for (final error in errors) error == null];
    } catch (e) {
      AppLog.warn('Could not write the file records of $gameKey', details: e);
      return List.filled(edits.length, false);
    }
  }

  Future<void> _settled(_Batch batch) async {
    for (var i = 0; i < _maxSettles; i++) {
      final waiting = batch.edits.length;
      final reads = batch.edits.any((edit) => edit.readsFiles);
      await Future<void>.delayed(reads ? settle : Duration.zero);
      if (batch.edits.length == waiting) return;
    }
  }

  static Future<List<String?>> _applyInIsolate(
    String path,
    String key,
    List<_Edit> edits,
  ) => Isolate.run(() => _applyAll(path, key, edits));

  /// Applies [edits] in order and writes once. Answers what went wrong with
  /// each, null for one that worked.
  static Future<List<String?>> _applyAll(
    String path,
    String key,
    List<_Edit> edits,
  ) async {
    if (edits.length > _maxBatch) throw ArgumentError('too many changes');
    LibraryRecords? stored;
    Object? unreadable;
    try {
      stored = LibraryRecords.readSync(path, key);
    } on Exception catch (e) {
      unreadable = e;
    }

    final errors = List<String?>.filled(edits.length, null);
    var records = stored;
    for (final (index, edit) in edits.indexed) {
      final before = edit.startsOver ? LibraryRecords(key: key) : records;
      if (before == null) {
        errors[index] = 'unreadable: $unreadable';
        continue;
      }
      try {
        records = await edit.applyTo(before);
      } catch (e) {
        errors[index] = '$e';
      }
    }
    if (records != null && !identical(records, stored)) _write(path, records);
    return errors;
  }

  static void _write(String path, LibraryRecords records) {
    if (path.isEmpty) throw ArgumentError.value(path, 'path', 'empty');
    final file = File(path);
    if (records.mods.isEmpty) {
      if (file.existsSync()) file.deleteSync();
      return;
    }
    if (records.root == null) throw StateError('records without a folder');
    // Renamed into place, so a crash leaves the old records and not half of
    // the new ones.
    file.parent.createSync(recursive: true);
    final fresh = File('$path.tmp')
      ..writeAsStringSync(records.encode(), flush: true);
    final _ = fresh.renameSync(path);
  }
}

/// One game's records, for code that changes library files and does not wait
/// for the records to follow.
class LibraryHashes {
  final LibraryHashStore _store;
  final String _gameKey;

  const LibraryHashes._(this._store, this._gameKey);

  void recordMod(String modDir) =>
      unawaited(_store.recordMod(_gameKey, modDir));

  void rehashFile(String modDir, String path) =>
      unawaited(_store.rehashFile(_gameKey, modDir, path));

  void renameMod(String oldName, String newName) =>
      unawaited(_store.renameMod(_gameKey, oldName, newName));

  void forgetMod(String name) => unawaited(_store.forgetMod(_gameKey, name));

  void setArchive(String name, String archive) =>
      unawaited(_store.setArchive(_gameKey, name, archive));
}

class _Batch {
  final List<_Edit> edits = [];
  late final Future<List<bool>> done;
}

/// One change to a game's records. Runs in the isolate that writes them.
sealed class _Edit {
  const _Edit();

  /// Whether mod files are open while this runs.
  bool get readsFiles => false;

  /// Whether this works without what is stored.
  bool get startsOver => false;

  /// The changed records, or [records] itself when nothing changed.
  FutureOr<LibraryRecords> applyTo(LibraryRecords records);
}

class _RecordMod extends _Edit {
  final String modDir;

  const _RecordMod(this.modDir);

  @override
  bool get readsFiles => true;

  @override
  Future<LibraryRecords> applyTo(LibraryRecords records) async {
    final dir = p.normalize(modDir);
    final name = p.basename(dir);
    if (!_isFolderName(name)) throw ArgumentError.value(modDir, 'modDir');

    final root = p.dirname(dir);
    final known = records.root;
    final mods = known != null && p.equals(known, root)
        ? {...records.mods}
        : <String, ModRecord>{};
    final before = mods.remove(name);
    if (Directory(dir).existsSync()) {
      mods[name] = ModRecord(
        files: await _hashMod(dir, records.key),
        archive: before?.archive,
      );
    }
    return records._with(mods, root: root);
  }

  static Future<List<PackFile>> _hashMod(String dir, String key) async {
    final layout = modLayoutOf(GameTypeX.fromKey(key));
    final tracked = trackedFilesIn(dir, layout);
    if (tracked.truncated) throw StateError('too many files in $dir');
    return [for (final path in tracked.files) await hashFile(dir, path)];
  }
}

class _RehashFile extends _Edit {
  final String modDir;
  final String path;

  const _RehashFile(this.modDir, this.path);

  @override
  bool get readsFiles => true;

  @override
  Future<LibraryRecords> applyTo(LibraryRecords records) async {
    final name = p.basename(p.normalize(modDir));
    final record = records.mods[name];
    final known = records.root;
    if (record == null || known == null) return records;
    if (!p.equals(p.join(known, name), modDir)) return records;
    if (!File(path).existsSync()) return records;

    final changed = await hashFile(modDir, relativePosix(modDir, path));
    return records._with({
      ...records.mods,
      name: ModRecord(
        files: [
          for (final file in record.files)
            file.path == changed.path ? changed : file,
        ],
        archive: record.archive,
      ),
    });
  }
}

class _RenameMod extends _Edit {
  final String oldName;
  final String newName;

  const _RenameMod(this.oldName, this.newName);

  @override
  LibraryRecords applyTo(LibraryRecords records) {
    if (!_isFolderName(newName)) throw ArgumentError.value(newName, 'newName');
    final mods = {...records.mods};
    final moved = mods.remove(oldName);
    final replaced = mods.remove(newName);
    if (moved == null && replaced == null) return records;
    if (moved != null) mods[newName] = moved;
    return records._with(mods);
  }
}

class _ForgetMod extends _Edit {
  final String name;

  const _ForgetMod(this.name);

  @override
  LibraryRecords applyTo(LibraryRecords records) {
    if (name.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
    if (!records.mods.containsKey(name)) return records;
    return records._with({...records.mods}..remove(name));
  }
}

class _SetArchive extends _Edit {
  final String name;
  final String archive;

  const _SetArchive(this.name, this.archive);

  @override
  LibraryRecords applyTo(LibraryRecords records) {
    if (archive.isEmpty) throw ArgumentError.value(archive, 'archive');
    final record = records.mods[name];
    if (record == null) return records;
    return records._with({
      ...records.mods,
      name: ModRecord(files: record.files, archive: archive),
    });
  }
}

class _AddBaselines extends _Edit {
  final String root;
  final Map<String, ModRecord> baselines;
  final bool replaceAll;

  const _AddBaselines(this.root, this.baselines, this.replaceAll);

  @override
  bool get startsOver => replaceAll;

  @override
  LibraryRecords applyTo(LibraryRecords records) {
    if (baselines.length > maxModsPerLibrary) {
      throw ArgumentError.value(baselines.length, 'baselines', 'too many');
    }
    if (!baselines.keys.every(_isFolderName)) {
      throw ArgumentError.value(baselines.keys, 'baselines', 'bad mod name');
    }
    final known = records.root;
    final kept = known == null || p.equals(known, root);
    return records._with({
      // Hashing a whole library takes minutes, in which a mod may go.
      for (final MapEntry(key: name, value: record) in baselines.entries)
        if (Directory(p.join(root, name)).existsSync()) name: record,
      if (kept) ...records.mods,
    }, root: root);
  }
}
