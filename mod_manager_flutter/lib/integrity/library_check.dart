import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../models/game_type.dart';
import '../packs/pack_installer.dart';
import 'file_scan.dart';
import 'integrity_finding.dart';
import 'library_hashes.dart';
import 'mod_check_input.dart';

/// Paths named in one finding.
const int _maxNamedPaths = 3;

/// What checking one mod library brought up.
class LibraryCheckResult {
  final List<IntegrityFinding> findings;

  /// Records for the mods that had none, to be stored after the check.
  final Map<String, ModRecord> baselines;

  /// Whether [baselines] take the place of everything recorded before.
  final bool rebaseline;

  /// The record each finding about a mod's files goes by. Once the stored one
  /// is another, Modlinq has changed the mod during the check.
  final Map<String, ModRecord> compared;

  const LibraryCheckResult({
    this.findings = const [],
    this.baselines = const {},
    this.rebaseline = false,
    this.compared = const {},
  });
}

typedef _Mod = ({
  String name,
  String dir,
  List<({String path, int bytes})> files,
});

/// Hashes the library and compares it with the records in [recordFile],
/// which stays as it is. Runs on a background isolate and stops with a
/// [StateError] when cancelled through the port it sends to [toMain].
Future<LibraryCheckResult> checkLibrary(
  ModCheckInput input,
  String recordFile, {
  SendPort? toMain,
  int maxFiles = maxFilesPerLibrary,
}) async {
  if (maxFiles < 1) throw ArgumentError.value(maxFiles, 'maxFiles');
  final abort = toMain == null ? null : DownloadAbort(toMain);
  try {
    final (records, restart) = _readRecords(input, recordFile);
    if (!Directory(input.libraryRoot).existsSync()) {
      final wasUsed = records.mods.isNotEmpty || input.enabled.isNotEmpty;
      final root = p.normalize(input.libraryRoot);
      return LibraryCheckResult(
        findings: [
          if (wasUsed)
            _finding(input, FindingKind.libraryMissing, detail: root),
        ],
      );
    }

    final scan = _scan(input, maxFiles);
    final meter = ProgressMeter(toMain, scan.bytes);
    final findings = [...scan.notChecked];
    final baselines = <String, ModRecord>{};
    for (final mod in scan.mods) {
      await checkpoint(abort);
      final record = records.mods[mod.name];
      try {
        if (record == null) {
          baselines[mod.name] = await _hashMod(mod, abort, meter);
        } else {
          findings.addAll([
            ?await _compareMod(input, mod, record, abort, meter),
          ]);
        }
      } on FileSystemException catch (e) {
        findings.add(notReadable(_scope, input.game, mod.name, e));
      }
    }
    if (!scan.truncated) findings.addAll(_goneMods(input, records));
    return LibraryCheckResult(
      findings: [
        ...findings,
        ..._summary(input, baselines.length, restart, scan),
      ],
      baselines: baselines,
      rebaseline: restart != null,
      compared: {
        for (final finding in findings)
          finding.subject: ?records.mods[finding.subject],
      },
    );
  } finally {
    abort?.close();
  }
}

const IntegrityScope _scope = IntegrityScope.library;

/// The stored records, or empty ones with the reason to start over.
(LibraryRecords, String?) _readRecords(ModCheckInput input, String path) {
  if (path.isEmpty) throw ArgumentError.value(path, 'path', 'empty');
  final key = input.game.key;
  final LibraryRecords records;
  try {
    records = LibraryRecords.readSync(path, key);
  } on Exception {
    return (LibraryRecords(key: key), 'Hash records were unreadable');
  }
  final root = records.root;
  if (root == null || p.equals(root, input.libraryRoot)) return (records, null);
  return (LibraryRecords(key: key), 'Library folder changed');
}

IntegrityFinding _finding(
  ModCheckInput input,
  FindingKind kind, {
  String mod = '',
  String? detail,
  int count = 0,
}) => IntegrityFinding(
  _scope,
  kind,
  gameKey: input.game.key,
  subject: mod,
  detail: detail,
  count: count,
);

typedef _Scan = ({
  List<_Mod> mods,
  List<IntegrityFinding> notChecked,
  int files,
  int bytes,
  bool truncated,
});

/// Lists the library's mods with their files, up to [maxFiles] in all.
_Scan _scan(ModCheckInput input, int maxFiles) {
  final listing = listModDirsBounded(input.libraryRoot, input.layout);
  final mods = <_Mod>[];
  final notChecked = <IntegrityFinding>[];
  var files = 0;
  var bytes = 0;
  var truncated = listing.truncated;
  for (final name in listing.names) {
    try {
      final mod = _listMod(input, name);
      if (mod == null) {
        notChecked.add(
          _finding(
            input,
            FindingKind.modNotChecked,
            mod: name,
            detail: 'more than $maxFilesPerMod files',
          ),
        );
        continue;
      }
      if (files + mod.files.length > maxFiles) {
        truncated = true;
        break;
      }
      files += mod.files.length;
      bytes += mod.files.fold(0, (sum, file) => sum + file.bytes);
      mods.add(mod);
    } on FileSystemException catch (e) {
      notChecked.add(notReadable(_scope, input.game, name, e));
    }
  }
  return (
    mods: mods,
    notChecked: notChecked,
    files: files,
    bytes: bytes,
    truncated: truncated,
  );
}

/// Null for a mod with more files than the check takes on.
_Mod? _listMod(ModCheckInput input, String name) {
  if (name.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
  final dir = p.join(input.libraryRoot, name);
  final tracked = trackedFilesIn(dir, input.layout);
  if (tracked.truncated) return null;
  return (
    name: name,
    dir: dir,
    files: [
      for (final path in tracked.files)
        (path: path, bytes: File(pathBelow(dir, path)).lengthSync()),
    ],
  );
}

Future<ModRecord> _hashMod(
  _Mod mod,
  DownloadAbort? abort,
  ProgressMeter meter,
) async {
  if (mod.files.length > maxFilesPerMod) throw StateError('too many files');
  return ModRecord(
    files: [
      for (final file in mod.files)
        await hashFile(mod.dir, file.path, abort: abort, meter: meter),
    ],
  );
}

Future<IntegrityFinding?> _compareMod(
  ModCheckInput input,
  _Mod mod,
  ModRecord record,
  DownloadAbort? abort,
  ProgressMeter meter,
) async {
  if (mod.files.length > maxFilesPerMod) throw StateError('too many files');
  final recorded = {for (final file in record.files) file.path: file};
  final changed = <String>[];
  final added = <String>[];
  for (final file in mod.files) {
    final known = recorded.remove(file.path);
    if (known == null) added.add(file.path);
    if (known == null || known.bytes != file.bytes) {
      if (known != null) changed.add(file.path);
      meter.add(file.bytes);
      continue;
    }
    final path = pathBelow(mod.dir, file.path);
    if (await _sumOrNull(path, abort, meter) != known.sha256) {
      changed.add(file.path);
    }
  }
  final missing = recorded.keys.toList();
  final paths = [...changed, ...missing, ...added];
  if (paths.isEmpty) return null;
  return IntegrityFinding(
    _scope,
    FindingKind.libraryModChanged,
    gameKey: input.game.key,
    subject: mod.name,
    detail: paths.take(_maxNamedPaths).join(', '),
    changed: changed.length,
    missing: missing.length,
    added: added.length,
    marketplace: input.marketplaceMods.contains(mod.name),
  );
}

/// Null for a file that cannot be read, which is as good as changed.
Future<String?> _sumOrNull(
  String path,
  DownloadAbort? abort,
  ProgressMeter meter,
) async {
  try {
    return await sha256OfFile(path, abort: abort, meter: meter);
  } on FileSystemException {
    return null;
  }
}

List<IntegrityFinding> _goneMods(ModCheckInput input, LibraryRecords records) {
  if (records.mods.length > maxModsPerLibrary) {
    throw StateError('too many mods recorded');
  }
  return [
    for (final name in records.mods.keys)
      if (!FileSystemEntity.isDirectorySync(p.join(input.libraryRoot, name)))
        _finding(input, FindingKind.libraryModGone, mod: name),
  ];
}

List<IntegrityFinding> _summary(
  ModCheckInput input,
  int baselines,
  String? restart,
  _Scan scan,
) {
  if (baselines > scan.mods.length) throw StateError('too many baselines');
  final kind = restart == null
      ? FindingKind.libraryBaseline
      : FindingKind.libraryRebaselined;
  return [
    if (baselines > 0) _finding(input, kind, detail: restart, count: baselines),
    if (scan.truncated)
      _finding(input, FindingKind.libraryTooLarge, count: scan.files),
  ];
}

/// The findings of [result] that still hold. Modlinq may have updated,
/// renamed or deleted a mod while its library was being hashed: such a mod has
/// another record by now, or none.
Future<List<IntegrityFinding>> dropOutdated(
  LibraryCheckResult result,
  String recordFile,
  String key,
) async {
  if (recordFile.isEmpty) throw ArgumentError.value(recordFile, 'recordFile');
  if (result.compared.isEmpty) return result.findings;
  final LibraryRecords now;
  try {
    now = await Isolate.run(() => LibraryRecords.readSync(recordFile, key));
  } on Exception {
    return result.findings;
  }
  return [
    for (final finding in result.findings)
      if (_sameRecord(
        result.compared[finding.subject],
        now.mods[finding.subject],
      ))
        finding,
  ];
}

bool _sameRecord(ModRecord? compared, ModRecord? now) {
  if (compared == null) return true;
  if (now == null || now.files.length != compared.files.length) return false;
  for (final (index, file) in compared.files.indexed) {
    final other = now.files[index];
    if (file.path != other.path || file.sha256 != other.sha256) return false;
  }
  return true;
}
