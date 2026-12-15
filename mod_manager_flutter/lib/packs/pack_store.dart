import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../services/app_log.dart';
import '../utils/path_helper.dart';
import 'pack_contents.dart';
import 'pack_manifest.dart';

/// How a pack on disk compares to what the app expects.
///
/// [outdated] means every file is intact but the pack belongs to another app
/// version: still usable until the matching one is installed. [damaged] means
/// the folder exists but its manifest or files do not match.
enum PackState { ok, outdated, missing, damaged }

class PackStatus {
  final PackState state;
  final String? detail;

  /// What a file-by-file check found, when one ran.
  final PackCounts? counts;

  const PackStatus(this.state, [this.detail, this.counts]);

  bool get usable => state == PackState.ok || state == PackState.outdated;

  /// The pack's size, when its manifest was read.
  int? get bytes => counts?.bytes;

  /// Share of the pack's files that match, 0..1. An extra file counts
  /// against it, so only a pack where every file matches is full.
  double get health {
    final known = counts;
    if (known == null) return usable ? 1.0 : 0.0;
    final total = known.listed + known.unexpected;
    if (total == 0) return usable ? 1.0 : 0.0;
    if (known.matching < 0 || known.matching > total) {
      throw StateError('pack counts out of range: ${known.matching} of $total');
    }
    return known.matching / total;
  }
}

/// Most children `removeLeftovers` looks at in one pass.
const int _maxRootEntries = 64;

/// Owns `<appData>/packs/`: one folder per installed game plus the
/// `.staging-`, `.old-` and `.download-` entries of an install in progress.
class PackStore {
  final String root;

  PackStore(this.root) {
    if (root.isEmpty) throw ArgumentError.value(root, 'root', 'must not be empty');
  }

  static String defaultRoot() => p.join(PathHelper.getAppDataPath(), 'packs');

  String dirOf(String key) {
    if (!packFolders.containsKey(key)) throw ArgumentError.value(key, 'key', 'not a pack');
    if (key.contains('/') || key.contains(r'\')) throw ArgumentError.value(key, 'key');
    return p.join(root, key);
  }

  /// Checks [key]'s folder against its manifest on a background isolate.
  Future<PackStatus> verify(String key, String appVersion) {
    if (appVersion.isEmpty) throw ArgumentError.value(appVersion, 'appVersion');
    return _verifyInIsolate(dirOf(key), key, appVersion);
  }

  static Future<PackStatus> _verifyInIsolate(String dir, String key, String version) {
    if (dir.isEmpty || key.isEmpty) throw ArgumentError('dir and key must be set');
    return Isolate.run(() => verifyDirSync(dir, key, version));
  }

  /// The synchronous check behind [verify], for code already on an isolate.
  static PackStatus verifyDirSync(String dir, String key, String version) {
    if (key.isEmpty || version.isEmpty) throw ArgumentError('key and version must be set');
    if (!Directory(dir).existsSync()) return const PackStatus(PackState.missing);

    final manifestFile = File(p.join(dir, packManifestName));
    final PackManifest manifest;
    try {
      manifest = PackManifest.decode(manifestFile.readAsStringSync());
    } on Object catch (e) {
      return PackStatus(PackState.damaged, 'manifest unreadable: $e');
    }
    if (manifest.key != key) {
      return PackStatus(PackState.damaged, 'manifest is for ${manifest.key}');
    }

    final scan = scanDirSync(dir, manifest);
    final problem = scan.problem;
    if (problem != null) return PackStatus(PackState.damaged, problem, scan.counts);
    if (manifest.version != version) {
      return PackStatus(PackState.outdated, 'pack ${manifest.version}', scan.counts);
    }
    return PackStatus(PackState.ok, null, scan.counts);
  }

  /// Puts [stagingDir] in place of [key]'s pack. The old pack is renamed
  /// aside first and renamed back when the swap fails, so a failure never
  /// leaves the game without its files.
  Future<void> swapIn(String key, String stagingDir) async {
    final target = Directory(dirOf(key));
    final staging = Directory(stagingDir);
    if (!await staging.exists()) throw StateError('no staging folder $stagingDir');

    final aside = Directory(p.join(root, '.old-$key'));
    if (await aside.exists()) {
      final _ = await aside.delete(recursive: true);
    }

    final hadPack = await target.exists();
    if (hadPack) {
      final _ = await target.rename(aside.path);
    }
    try {
      final _ = await staging.rename(target.path);
    } on Object {
      if (hadPack) {
        final _ = await aside.rename(target.path);
      }
      rethrow;
    }

    try {
      if (await aside.exists()) {
        final _ = await aside.delete(recursive: true);
      }
    } on FileSystemException catch (e) {
      // Swept up by removeLeftovers on the next start.
      AppLog.warn('Could not delete old pack $key', details: '$e');
    }
  }

  /// Deletes every entry under [root] that is not an installed pack: removed
  /// games and half-finished installs. Returns the names it deleted, and
  /// why [root] could not be read, if it could not.
  Future<({List<String> removed, String? error})> removeLeftovers(Set<String> installed) async {
    if (installed.length > packKeys.length) throw ArgumentError('too many installed games');
    final dir = Directory(root);
    if (!await dir.exists()) return (removed: const <String>[], error: null);

    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException catch (e) {
      AppLog.warn('Could not list $root', details: '$e');
      return (removed: const <String>[], error: '$e');
    }
    if (entries.length > _maxRootEntries) {
      AppLog.warn('More than $_maxRootEntries entries in $root, cleaning the first ones');
    }

    final removed = <String>[];
    final limit = entries.length < _maxRootEntries ? entries.length : _maxRootEntries;
    for (var i = 0; i < limit; i++) {
      final name = p.basename(entries[i].path);
      if (installed.contains(name) && entries[i] is Directory) continue;
      try {
        final _ = await entries[i].delete(recursive: true);
        removed.add(name);
      } on FileSystemException catch (e) {
        AppLog.warn('Could not delete leftover pack entry $name', details: '$e');
      }
    }
    return (removed: removed, error: null);
  }

  /// Deletes [key]'s pack. True when nothing of it is left.
  Future<bool> delete(String key) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key', 'not a pack');
    final dir = Directory(dirOf(key));
    if (!p.equals(p.dirname(dir.path), p.normalize(root))) {
      throw StateError('pack folder ${dir.path} is outside $root');
    }
    if (!await dir.exists()) return true;

    try {
      final _ = await dir.delete(recursive: true);
    } on FileSystemException catch (e) {
      AppLog.warn('Could not delete pack $key', details: '$e');
    }
    return !await dir.exists();
  }
}
