import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/game_type.dart';
import '../packs/pack_installer.dart';
import '../packs/pack_manifest.dart';
import '../services/nte_mod_library.dart';
import 'integrity_finding.dart';

const int maxModsPerLibrary = 5000;
const int maxFilesPerMod = 20000;
const int maxFilesPerLibrary = 200000;
const int maxLeftoverEntries = 10000;
const int maxAddonsEntries = 2000;
const int maxFindingsPerStage = 2000;

/// Read at once when two files are compared. A cancel waits for one of these.
const int _compareChunk = 1 << 20;

/// Written by the system next to a mod's files, never part of the mod.
const Set<String> _systemFiles = {'desktop.ini', 'thumbs.db', '.ds_store'};

/// How a game takes its mods.
enum ModLayout {
  /// One link per mod in the folder the game's mod loader reads.
  links,

  /// Copies below the game's `~mods`, plugins next to its binary.
  pakCopies,

  /// Copies in Deadlock's `addons`, named after their load-order slot.
  deadlockSlots,
}

ModLayout modLayoutOf(GameType game) => switch (game) {
  GameType.zzz ||
  GameType.wutheringWaves ||
  GameType.endfield => ModLayout.links,
  GameType.nte || GameType.silverPalace => ModLayout.pakCopies,
  GameType.deadlock => ModLayout.deadlockSlots,
};

/// Reports how far a scan is as 0..1, once per whole percent at most.
class ProgressMeter {
  final SendPort? _toMain;
  final int _total;
  int _done = 0;
  int _percent = -1;

  ProgressMeter(this._toMain, this._total) {
    if (_total < 0) throw ArgumentError.value(_total, 'total');
  }

  void add(int amount) {
    if (amount < 0) throw ArgumentError.value(amount, 'amount');
    _done += amount;
    final percent = _done >= _total ? 100 : _done * 100 ~/ _total;
    if (percent == _percent) return;
    _percent = percent;
    _toMain?.send(percent / 100);
  }
}

/// One mod that cannot be read does not end the check of the others.
IntegrityFinding notReadable(
  IntegrityScope scope,
  GameType game,
  String mod,
  FileSystemException error,
) {
  final path = error.path;
  return IntegrityFinding(
    scope,
    FindingKind.modNotChecked,
    gameKey: game.key,
    subject: mod,
    detail: 'cannot read ${path == null ? 'its files' : p.normalize(path)}',
  );
}

/// Lets a waiting cancel arrive between two blocking steps, and stops on it.
Future<void> checkpoint(DownloadAbort? abort) async {
  if (abort == null) return;
  await Future<void>.delayed(Duration.zero);
  abort.throwIfRequested();
}

/// The mod folders in [libraryRoot], the same ones the mods screen shows.
({List<String> names, bool truncated}) listModDirsBounded(
  String libraryRoot,
  ModLayout layout,
) {
  if (libraryRoot.isEmpty) {
    throw ArgumentError.value(libraryRoot, 'libraryRoot', 'must not be empty');
  }
  final names = <String>[];
  for (final entity in Directory(libraryRoot).listSync()) {
    if (entity is! Directory) continue;
    final name = p.basename(entity.path);
    if (!_isModName(name, layout)) continue;
    if (names.length >= maxModsPerLibrary) {
      return (names: names..sort(), truncated: true);
    }
    names.add(name);
  }
  return (names: names..sort(), truncated: false);
}

bool _isModName(String name, ModLayout layout) {
  // Records are keyed by name and refuse separators.
  if (name.contains(r'\')) return false;
  if (layout != ModLayout.links) return true;
  return !name.startsWith('.') && !name.startsWith('__');
}

/// The files of the mod in [modDir] that count as the mod, sorted, relative
/// and with forward slashes. Links are not followed.
({List<String> files, bool truncated}) trackedFilesIn(
  String modDir,
  ModLayout layout, {
  int maxFiles = maxFilesPerMod,
}) {
  if (modDir.isEmpty) {
    throw ArgumentError.value(modDir, 'modDir', 'must not be empty');
  }
  final walk = walkBoundedSync(modDir, maxFiles);
  final files = <String>[];
  for (final entity in walk.entries) {
    if (entity is! File) continue;
    final path = relativePosix(modDir, entity.path);
    if (_isTracked(path, layout)) files.add(path);
  }
  return (files: files..sort(), truncated: walk.truncated);
}

bool _isTracked(String path, ModLayout layout) {
  // A record could not be read back with such a name in it.
  if (!isSafePackPath(path)) return false;
  final name = p.posix.basename(path);
  if (layout != ModLayout.links) return !NteModLibrary.isHelperFile(name);
  return !_systemFiles.contains(name.toLowerCase());
}

/// [relative] below [dir], with the platform's own separators.
String pathBelow(String dir, String relative) =>
    p.join(dir, p.joinAll(relative.split('/')));

/// The file at [relative] below [dir] with its size and sum.
Future<PackFile> hashFile(
  String dir,
  String relative, {
  DownloadAbort? abort,
  ProgressMeter? meter,
}) async {
  if (!isSafePackPath(relative)) {
    throw ArgumentError.value(relative, 'relative', 'unsafe');
  }
  final path = pathBelow(dir, relative);
  return PackFile(
    path: relative,
    bytes: File(path).lengthSync(),
    sha256: await sha256OfFile(path, abort: abort, meter: meter),
  );
}

Future<String> sha256OfFile(
  String path, {
  DownloadAbort? abort,
  ProgressMeter? meter,
}) async {
  if (path.isEmpty) throw ArgumentError.value(path, 'path', 'empty');
  await checkpoint(abort);
  return '${await sha256.bind(_chunks(path, abort, meter)).first}';
}

Stream<List<int>> _chunks(
  String path,
  DownloadAbort? abort,
  ProgressMeter? meter,
) async* {
  await for (final chunk in File(path).openRead()) {
    abort?.throwIfRequested();
    meter?.add(chunk.length);
    yield chunk;
  }
}

/// Whether two files hold the same bytes. Only the sizes are read when those
/// differ already.
Future<bool> sameContent(String a, String b, {DownloadAbort? abort}) async {
  if (a.isEmpty || b.isEmpty) throw ArgumentError('two files are needed');
  await checkpoint(abort);
  final size = File(a).lengthSync();
  if (size != File(b).lengthSync()) return false;

  final left = File(a).openSync();
  try {
    final right = File(b).openSync();
    try {
      return await _sameBytes(left, right, size, abort);
    } finally {
      right.closeSync();
    }
  } finally {
    left.closeSync();
  }
}

Future<bool> _sameBytes(
  RandomAccessFile a,
  RandomAccessFile b,
  int size,
  DownloadAbort? abort,
) async {
  final bufferA = Uint8List(_compareChunk);
  final bufferB = Uint8List(_compareChunk);
  final chunks = size ~/ _compareChunk + 1;
  for (var chunk = 0; chunk < chunks; chunk++) {
    abort?.throwIfRequested();
    final read = await _fill(a, bufferA);
    if (read != await _fill(b, bufferB)) return false;
    for (var i = 0; i < read; i++) {
      if (bufferA[i] != bufferB[i]) return false;
    }
    if (read < _compareChunk) return true;
  }
  return true;
}

/// Reads until [buffer] is full or the file ends: one read may return less.
Future<int> _fill(RandomAccessFile file, Uint8List buffer) async {
  if (buffer.isEmpty) throw ArgumentError.value(buffer, 'buffer', 'empty');
  var filled = 0;
  for (var i = 0; i < buffer.length && filled < buffer.length; i++) {
    final read = await file.readInto(buffer, filled);
    if (read <= 0) break;
    filled += read;
  }
  return filled;
}
