import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../services/game_process_watch.dart';
import '../../services/verified_download.dart';
import 'everlight_pins.dart';
import 'silver_palace_detection.dart';

enum EverlightState { notInstalled, installed, missingFiles, unsupported }

const int _maxVersionChars = 32;
const String _unknownVersion = '(unknown version)';
const int _maxSigChars = 1024 * 1024;
final RegExp _folderLine =
    RegExp(r'^([ \t]*Folder[ \t]*=[ \t]*)[^\r\n]*', multiLine: true);

String everlightUnsupportedMessage(String version) =>
    'Silver Palace $version is newer than the loader Modlinq knows. Update Modlinq.';

/// A refusal the user can act on. [message] is shown as is.
class EverlightRefusal implements Exception {
  final String message;

  const EverlightRefusal(this.message);

  @override
  String toString() => message;
}

const String _closeGameMessage = 'Close Silver Palace first.';
const String _undoFailedPrefix =
    'Could not put the game folder back. Your files are kept in ';
const String _stagePrefix = '.modlinq-everlight-';

/// Order files go in: the loader first, the wrappers last, so a wrapper never
/// sits in the game folder without Everlight behind it.
const List<int> _placeOrder = [2, 3, 4, 0, 1];

String _foreignWrapperMessage(String path) =>
    '$path is not a dbghelp.dll Modlinq installed. Move it away, then try again.';

/// What is on disk next to the game right now.
class EverlightStatus {
  /// The pin matching this game build, null when the build is unknown.
  final EverlightPin? pin;
  final String gameVersion;

  /// Every install target path, and whether the file exists.
  final Map<String, bool> present;

  /// When the loader last wrote its log, null when it never has.
  final DateTime? lastLoad;

  /// False when a present file differs from what the pin installs.
  final bool intact;

  const EverlightStatus({
    required this.pin,
    required this.gameVersion,
    required this.present,
    required this.lastLoad,
    this.intact = true,
  });

  bool get anyPresent => present.values.any((v) => v);

  EverlightState get state {
    if (pin == null) return EverlightState.unsupported;
    if (!anyPresent) return EverlightState.notInstalled;
    if (intact && present.values.every((v) => v)) {
      return EverlightState.installed;
    }
    return EverlightState.missingFiles;
  }
}

class EverlightInstaller {
  final SilverPalaceInstall _game;
  final Map<String, EverlightPin> pins;
  final String repoBase;
  final GameProcessWatch? processes;

  /// Target indexes whose undo step is forced to fail. Empty outside tests.
  final Set<int> _undoFaults;

  EverlightInstaller({
    required SilverPalaceInstall install,
    this.pins = everlightPins,
    this.repoBase = everlightRepoBase,
    this.processes,
    Set<int> undoFaults = const {},
  })  : _game = install,
        _undoFaults = undoFaults {
    if (!install.valid) {
      throw ArgumentError.value(install.path, 'install', 'not a valid install');
    }
    if (install.path.isEmpty) {
      throw ArgumentError.value(install.path, 'install', 'empty path');
    }
  }

  String get _loaderDir => p.join(_game.binariesPath, 'Everlight');

  String get rootWrapper => p.join(_game.path, 'dbghelp.dll');
  String get win64Wrapper => p.join(_game.binariesPath, 'dbghelp.dll');
  String get asi => p.join(_loaderDir, 'Everlight.asi');
  String get cfg => p.join(_loaderDir, 'Configuration', 'Everlight.cfg');
  String get sig => p.join(_loaderDir, 'Configuration', 'Everlight.sig');
  String get log => p.joinAll([
    _game.binariesPath,
    ...p.posix.split(everlightLogRelative),
  ]);

  List<String> get targets => [rootWrapper, win64Wrapper, asi, cfg, sig];

  Future<EverlightStatus> status() async {
    final paths = [_game.exePath, _game.baseDllPath];
    if (paths.any((e) => e.isEmpty)) {
      throw StateError('install has no binary paths');
    }
    final toHash = [...paths, rootWrapper, win64Wrapper, asi];
    final hashes = await Isolate.run(() => _hashFiles(toHash));
    if (hashes.length != toHash.length) {
      throw StateError('expected ${toHash.length} hashes, got ${hashes.length}');
    }
    final candidate = hashes[0] == null ? null : pins[hashes[0]];
    final pin = candidate != null && candidate.baseDllSha256 == hashes[1]
        ? candidate
        : null;

    final present = <String, bool>{
      for (final t in targets) t: File(t).existsSync(),
    };
    return EverlightStatus(
      pin: pin,
      gameVersion: _readVersion(),
      present: present,
      lastLoad: _lastLoad(),
      intact: pin == null || _matchesPin(pin, hashes.sublist(2)),
    );
  }

  /// True when every present file is what [pin] installs. [hashes] are the
  /// root wrapper, Win64 wrapper and asi, null where the file is missing.
  bool _matchesPin(EverlightPin pin, List<String?> hashes) {
    if (hashes.length != 3) throw ArgumentError.value(hashes.length, 'hashes');
    final wrapper = pin.sha256ByRepoPath[everlightWrapperPath];
    final loader = pin.sha256ByRepoPath[everlightAsiPath];
    if (wrapper == null || loader == null) {
      throw StateError('pin has no wrapper or asi hash');
    }
    final expected = [wrapper, wrapper, loader];
    for (var i = 0; i < expected.length; i++) {
      if (File(targets[i]).existsSync() && hashes[i] != expected[i]) {
        return false;
      }
    }
    return _cfgIsOurs() && _sigFolderIsOurs();
  }

  bool _cfgIsOurs() {
    final file = File(cfg);
    if (!file.existsSync()) return true;
    try {
      final bytes = file.readAsBytesSync();
      return bytes.length == everlightCfg.length &&
          bytes.indexed.every((e) => e.$2 == everlightCfg.codeUnitAt(e.$1));
    } on FileSystemException {
      return false;
    }
  }

  bool _sigFolderIsOurs() {
    final file = File(sig);
    if (!file.existsSync()) return true;
    try {
      if (file.lengthSync() > everlightMaxFileBytes) return false;
      final text = String.fromCharCodes(file.readAsBytesSync());
      final m = _folderLine.firstMatch(text);
      return m != null &&
          m[0]!.substring(m[1]!.length).trim() ==
              SilverPalaceInstall.modFolderName;
    } on FileSystemException {
      return false;
    }
  }

  String _readVersion() {
    if (_game.versionFile.isEmpty) {
      throw StateError('install has no version file path');
    }
    if (!p.isWithin(_game.path, _game.versionFile)) {
      throw StateError('version file is outside the game folder');
    }
    try {
      final lines = File(_game.versionFile).readAsLinesSync();
      if (lines.isEmpty) return _unknownVersion;
      final first = lines.first.trim();
      if (first.isEmpty) return _unknownVersion;
      return first.length > _maxVersionChars
          ? first.substring(0, _maxVersionChars)
          : first;
    } on FileSystemException {
      return _unknownVersion;
    } on FormatException {
      return _unknownVersion;
    }
  }

  DateTime? _lastLoad() {
    if (_game.binariesPath.isEmpty) {
      throw StateError('install has no binaries path');
    }
    if (log.isEmpty || !p.isWithin(_game.binariesPath, log)) {
      throw StateError('log path is outside the game binaries folder');
    }
    try {
      final file = File(log);
      return file.existsSync() ? file.lastModifiedSync() : null;
    } on FileSystemException {
      return null;
    }
  }

  /// Installs or repairs Everlight. Repair is the same call.
  Future<EverlightStatus> install() async {
    final before = await status();
    final pin = before.pin;
    if (pin == null) {
      throw EverlightRefusal(everlightUnsupportedMessage(before.gameVersion));
    }
    await _refuseWhileRunning();
    final known = knownWrapperHashes(pins);
    await _refuseForeignWrappers(known);

    final temp = Directory(_game.path).createTempSync(_stagePrefix);
    var keepTemp = false;
    try {
      final staged = await _stage(pin, temp.path);
      await _refuseForeignWrappers(known);
      _placeAll(staged, p.join(temp.path, 'backup'));
    } on StateError catch (e) {
      keepTemp = e.message.startsWith(_undoFailedPrefix);
      rethrow;
    } finally {
      if (!keepTemp) temp.deleteSync(recursive: true);
    }
    return status();
  }

  Future<void> _refuseForeignWrappers(Set<String> known) async {
    if (known.isEmpty) throw StateError('no known wrapper hashes');
    for (final w in [rootWrapper, win64Wrapper]) {
      if (!await _isKnownWrapper(w, known, missingOk: true)) {
        throw EverlightRefusal(_foreignWrapperMessage(w));
      }
    }
  }

  /// Removes what Modlinq installed. Returns the wrapper paths it kept
  /// because they are not Modlinq's.
  Future<List<String>> remove() async {
    await _refuseWhileRunning();
    if (!Directory(_game.path).existsSync()) {
      throw StateError('game folder is gone');
    }
    final known = knownWrapperHashes(pins);
    if (known.isEmpty) throw StateError('no known wrapper hashes');
    final kept = <String>[];
    for (final w in [rootWrapper, win64Wrapper]) {
      if (FileSystemEntity.typeSync(w) == FileSystemEntityType.notFound) {
        continue;
      }
      if (await _isKnownWrapper(w, known, missingOk: false)) {
        File(w).deleteSync();
      } else {
        kept.add(w);
      }
    }
    for (final f in [asi, cfg, sig, log]) {
      if (FileSystemEntity.typeSync(f) == FileSystemEntityType.file) {
        File(f).deleteSync();
      }
    }
    for (final d in [p.dirname(cfg), _loaderDir]) {
      _deleteIfEmpty(d);
    }
    return kept;
  }

  /// [sig] with the value of its first `Folder =` line set to [folder].
  /// Appends the line when there is none. Line endings are kept.
  static String withSigFolder(String sig, String folder) {
    if (folder.isEmpty || folder.contains('\r') || folder.contains('\n')) {
      throw ArgumentError.value(folder, 'folder', 'must be one line');
    }
    if (sig.length > _maxSigChars) {
      throw ArgumentError.value(sig.length, 'sig', 'too long');
    }
    final line = _folderLine;
    if (line.hasMatch(sig)) {
      return sig.replaceFirstMapped(line, (m) => '${m[1]}$folder');
    }
    final eol = sig.contains('\r\n') ? '\r\n' : '\n';
    return sig.isEmpty ? 'Folder = $folder' : '$sig${eol}Folder = $folder';
  }

  Future<void> _refuseWhileRunning() async {
    if (!Directory(_game.path).existsSync()) {
      throw StateError('game folder is gone');
    }
    final watch = processes ?? GameProcessWatch();
    if (await watch.isRunning(SilverPalaceDetection.shippingExe)) {
      throw const EverlightRefusal(_closeGameMessage);
    }
  }

  /// True when [path] is a file with a known wrapper hash. A missing path
  /// counts as fine only with [missingOk].
  Future<bool> _isKnownWrapper(
    String path,
    Set<String> known, {
    required bool missingOk,
  }) async {
    if (path.isEmpty) throw ArgumentError.value(path, 'path', 'empty');
    if (known.isEmpty) throw StateError('no known wrapper hashes');
    final type = FileSystemEntity.typeSync(path);
    if (type == FileSystemEntityType.notFound) return missingOk;
    if (type != FileSystemEntityType.file) return false;
    try {
      final digest = await sha256.bind(File(path).openRead()).first;
      return known.contains(digest.toString());
    } on FileSystemException {
      return false;
    }
  }

  /// Downloads the three files into [tempPath] and writes the five staged
  /// files. Returns their paths in [targets] order.
  Future<List<String>> _stage(EverlightPin pin, String tempPath) async {
    if (tempPath.isEmpty) throw ArgumentError.value(tempPath, 'tempPath');
    final names = ['wrapper.dll', 'Everlight.asi', 'Everlight.sig'];
    if (names.length != everlightRepoPaths.length) {
      throw StateError('repo path list changed');
    }
    final urls = <String>[];
    final paths = <String>[];
    final hashes = <String>[];
    for (var i = 0; i < everlightRepoPaths.length; i++) {
      final repoPath = everlightRepoPaths[i];
      final hash = pin.sha256ByRepoPath[repoPath];
      if (hash == null) throw StateError('pin has no hash for $repoPath');
      urls.add(everlightUrl(repoBase, pin.commit, repoPath));
      paths.add(p.join(tempPath, names[i]));
      hashes.add(hash);
    }
    await Isolate.run(
      () => _downloadAll(urls, paths, hashes, everlightMaxFileBytes),
    );

    final cfgPath = p.join(tempPath, 'Everlight.cfg');
    final wrapperCopy = p.join(tempPath, 'wrapper2.dll');
    final sigText = File(paths[2]).readAsStringSync();
    File(paths[2]).writeAsStringSync(
      withSigFolder(sigText, SilverPalaceInstall.modFolderName),
    );
    File(cfgPath).writeAsStringSync(everlightCfg);
    final _ = File(paths[0]).copySync(wrapperCopy);
    return [paths[0], wrapperCopy, paths[1], cfgPath, paths[2]];
  }

  /// Moves each staged file onto its target, parking what was there under
  /// [backupDir]. On any failure everything goes back and the error is
  /// rethrown.
  void _placeAll(List<String> staged, String backupDir) {
    final all = targets;
    if (staged.length != all.length || _placeOrder.length != all.length) {
      throw ArgumentError.value(staged.length, 'staged', 'wrong count');
    }
    if (backupDir.isEmpty) throw ArgumentError.value(backupDir, 'backupDir');
    final backups = <int, String>{};
    final placed = <int>[];
    final made = <Directory>[];
    try {
      Directory(backupDir).createSync(recursive: true);
      for (var n = 0; n < _placeOrder.length; n++) {
        final i = _placeOrder[n];
        if (FileSystemEntity.typeSync(all[i]) != FileSystemEntityType.notFound) {
          final parked = p.join(backupDir, '$i');
          final _ = File(all[i]).renameSync(parked);
          backups[i] = parked;
        }
        made.addAll(_makeParents(all[i]));
        final _ = File(staged[i]).renameSync(all[i]);
        placed.add(i);
      }
    } on Object catch (e) {
      if (!_undo(all, placed, backups, made)) {
        throw StateError(
          '$_undoFailedPrefix${p.dirname(backupDir)}: $e',
        );
      }
      rethrow;
    }
  }

  /// Creates the missing folders above [target], outermost first. Returns
  /// them in creation order.
  List<Directory> _makeParents(String target) {
    if (target.isEmpty) throw ArgumentError.value(target, 'target', 'empty');
    if (!p.isWithin(_game.path, target)) {
      throw StateError('$target is outside the game folder');
    }
    final missing = <String>[];
    var dir = p.dirname(target);
    for (var i = 0; i < 16 && !Directory(dir).existsSync(); i++) {
      if (!p.isWithin(_game.path, dir)) break;
      missing.add(dir);
      dir = p.dirname(dir);
    }
    final made = <Directory>[];
    for (final d in missing.reversed) {
      made.add(Directory(d)..createSync());
    }
    return made;
  }

  /// Puts the game folder back after a failed placement. Returns false when
  /// a step failed, in which case the backups stay where they are.
  ///
  /// Placed wrappers go first; if one stays, the loader files stay too. A
  /// loader file that replaced an old one is not deleted but overwritten by
  /// its backup, so a failed restore leaves the new file, never a gap. Wrapper
  /// backups come back only after every loader restore worked.
  bool _undo(
    List<String> all,
    List<int> placed,
    Map<int, String> backups,
    List<Directory> made,
  ) {
    if (placed.length > all.length || backups.length > all.length) {
      throw StateError('undo state is larger than the target list');
    }
    if (_placeOrder.length != all.length) {
      throw StateError('place order does not match the targets');
    }
    var ok = true;
    var wrappersGone = true;
    for (final i in placed.reversed) {
      final wrapper = i < 2;
      if (!wrapper && !wrappersGone) {
        ok = false;
        continue;
      }
      if (!wrapper && backups.containsKey(i)) continue;
      var failed = _undoFaults.contains(i);
      if (!failed) {
        try {
          File(all[i]).deleteSync();
        } on FileSystemException {
          failed = true;
        }
      }
      if (failed) {
        ok = false;
        if (wrapper) wrappersGone = false;
      }
    }
    if (!wrappersGone) return false;
    var loaderBack = true;
    for (final i in _placeOrder) {
      final parked = backups[i];
      if (parked == null || (i < 2 && !loaderBack)) continue;
      var failed = _undoFaults.contains(i);
      if (!failed) {
        try {
          final _ = File(parked).renameSync(all[i]);
        } on FileSystemException {
          failed = true;
        }
      }
      if (failed) {
        ok = false;
        if (i >= 2) loaderBack = false;
      }
    }
    if (ok) {
      for (final d in made.reversed) {
        _deleteIfEmpty(d.path);
      }
    }
    return ok;
  }

  /// Deletes [path] when it is a folder with nothing in it.
  static void _deleteIfEmpty(String path) {
    if (path.isEmpty) throw ArgumentError.value(path, 'path', 'empty');
    if (!p.isAbsolute(path)) throw ArgumentError.value(path, 'path', 'relative');
    final dir = Directory(path);
    if (!dir.existsSync()) return;
    try {
      if (dir.listSync().isEmpty) dir.deleteSync();
    } on FileSystemException {
      // Still in use or filled in the meantime: leave it.
    }
  }
}

/// Streams each file through sha256. A missing or unreadable file is null.
Future<List<String?>> _hashFiles(List<String> paths) async {
  if (paths.isEmpty) throw ArgumentError.value(paths, 'paths', 'empty');
  if (paths.length > 8) throw ArgumentError.value(paths, 'paths', 'too many');
  final out = <String?>[];
  for (final path in paths) {
    try {
      final digest = await sha256.bind(File(path).openRead()).first;
      out.add(digest.toString());
    } on FileSystemException {
      out.add(null);
    }
  }
  return out;
}

/// Runs inside one isolate, so only plain strings cross over.
Future<void> _downloadAll(
  List<String> urls,
  List<String> paths,
  List<String> hashes,
  int maxBytes,
) async {
  if (urls.length != paths.length || urls.length != hashes.length) {
    throw ArgumentError('download lists differ in length');
  }
  if (urls.length > 8) throw ArgumentError.value(urls.length, 'urls', 'too many');
  for (var i = 0; i < urls.length; i++) {
    await downloadVerified(
      url: urls[i],
      target: paths[i],
      sha256: hashes[i],
      maxBytes: maxBytes,
    );
  }
}
