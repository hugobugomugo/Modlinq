import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'pack_contents.dart';

/// Most entries a pack folder may hold, folders included.
const int _maxPackEntries = maxPackFiles * 2;

final RegExp _keyPattern = RegExp(r'^[a-z0-9]+$');
final RegExp _shaPattern = RegExp(r'^[0-9a-f]{64}$');

/// One file a pack carries, by pack-relative posix path.
class PackFile {
  final String path;
  final int bytes;
  final String sha256;

  const PackFile({required this.path, required this.bytes, required this.sha256});

  Map<String, Object> toJson() => {'path': path, 'bytes': bytes, 'sha256': sha256};

  /// Reads a `files` list, throwing [FormatException] on anything malformed,
  /// a path listed twice or more than [maxFiles] entries.
  static List<PackFile> decodeList(Object? files, int maxFiles) {
    if (files is! List) throw const FormatException('files missing');
    if (files.length > maxFiles) throw FormatException('more than $maxFiles files');

    final seen = <String>{};
    final decoded = <PackFile>[];
    for (final Object? entry in files) {
      final file = _decode(entry);
      if (!seen.add(file.path)) throw FormatException('duplicate ${file.path}');
      decoded.add(file);
    }
    return decoded;
  }

  static PackFile _decode(Object? entry) {
    if (entry is! Map<String, dynamic>) throw const FormatException('file entry is not an object');

    final path = entry['path'];
    final bytes = entry['bytes'];
    final sha = entry['sha256'];
    if (path is! String || !isSafePackPath(path)) {
      throw FormatException('unsafe path $path');
    }
    if (bytes is! int || bytes < 0) throw FormatException('bad size for $path');
    if (sha is! String || !_shaPattern.hasMatch(sha)) {
      throw FormatException('bad sha256 for $path');
    }
    return PackFile(path: path, bytes: bytes, sha256: sha);
  }
}

/// The list of files a pack carries, written into the pack as
/// `manifest.json`.
class PackManifest {
  final String key;
  final String version;
  final List<PackFile> files;

  const PackManifest({required this.key, required this.version, required this.files});

  String encode() {
    if (!_keyPattern.hasMatch(key)) throw StateError('bad pack key "$key"');
    if (files.length > maxPackFiles) throw StateError('too many files in pack $key');
    return const JsonEncoder.withIndent('  ').convert({
      'key': key,
      'version': version,
      'files': files,
    });
  }

  /// Reads a manifest, throwing [FormatException] on anything malformed:
  /// a pack is only trusted when every field is exactly what it should be.
  static PackManifest decode(String json) {
    final Object? root = jsonDecode(json);
    if (root is! Map<String, dynamic>) throw const FormatException('manifest is not an object');

    final key = root['key'];
    final version = root['version'];
    if (key is! String || !_keyPattern.hasMatch(key)) {
      throw const FormatException('manifest key missing or invalid');
    }
    if (version is! String || version.isEmpty || version.length > 64) {
      throw const FormatException('manifest version missing or invalid');
    }
    return PackManifest(
      key: key,
      version: version,
      files: PackFile.decodeList(root['files'], maxPackFiles),
    );
  }
}

/// Whether [path] is a plain relative posix path that stays inside the pack.
bool isSafePackPath(String path) {
  if (path.isEmpty || path.length > 512) return false;
  if (path.contains(r'\') || path.contains(':') || path.startsWith('/')) return false;

  final parts = path.split('/');
  if (parts.length > 32) return false;
  for (final part in parts) {
    if (part.isEmpty || part == '.' || part == '..') return false;
  }
  return true;
}

/// Lists every file under [dir] except a top-level `manifest.json`, sorted
/// by path, with size and sha256.
PackManifest buildManifestSync(String dir, String key, String version) {
  if (!_keyPattern.hasMatch(key)) throw ArgumentError.value(key, 'key', 'not a pack key');
  if (version.isEmpty) throw ArgumentError.value(version, 'version', 'must not be empty');

  final files = <PackFile>[];
  for (final entity in listBoundedSync(dir, _maxPackEntries)) {
    if (entity is Link) throw StateError('link in pack: ${entity.path}');
    if (entity is! File) continue;

    final path = relativePosix(dir, entity.path);
    if (path == packManifestName) continue;
    if (!isSafePackPath(path)) throw StateError('unsafe path in pack: $path');
    if (files.length >= maxPackFiles) throw StateError('more than $maxPackFiles files in $dir');

    final bytes = entity.readAsBytesSync();
    files.add(PackFile(path: path, bytes: bytes.length, sha256: '${sha256.convert(bytes)}'));
  }

  files.sort((a, b) => a.path.compareTo(b.path));
  return PackManifest(key: key, version: version, files: files);
}

/// How much of a pack folder matches its manifest. [bytes] is the sum of
/// the sizes the manifest lists, i.e. the pack's size.
class PackCounts {
  final int listed;
  final int matching;
  final int unexpected;
  final int bytes;

  const PackCounts({
    required this.listed,
    required this.matching,
    required this.unexpected,
    required this.bytes,
  });
}

/// Null when [dir] holds exactly what [manifest] lists (plus the manifest
/// itself), else the first problem: `missing <path>`, `changed <path>` or
/// `unexpected <path>`.
String? checkDirSync(String dir, PackManifest manifest) => scanDirSync(dir, manifest).problem;

/// Checks every file [manifest] lists against [dir] and counts what matches,
/// instead of stopping at the first problem. [problem] is the first one, in
/// the order [checkDirSync] reports.
({PackCounts counts, String? problem}) scanDirSync(String dir, PackManifest manifest) {
  if (dir.isEmpty) throw ArgumentError.value(dir, 'dir', 'must not be empty');
  final listed = manifest.files.length;
  final dirExists = Directory(dir).existsSync();
  if (!dirExists || listed > maxPackFiles) {
    return (
      counts: PackCounts(listed: listed, matching: 0, unexpected: 0, bytes: 0),
      problem: dirExists ? 'too many files listed' : 'missing $dir',
    );
  }

  final files = _scanListed(dir, manifest);
  final extra = _scanUnexpected(dir, files.paths);
  return (
    counts: PackCounts(
      listed: listed,
      matching: files.matching,
      unexpected: extra.unexpected,
      bytes: files.bytes,
    ),
    problem: files.problem ?? extra.problem,
  );
}

({int matching, int bytes, Set<String> paths, String? problem}) _scanListed(
  String dir,
  PackManifest manifest,
) {
  if (dir.isEmpty) throw ArgumentError.value(dir, 'dir', 'must not be empty');
  if (manifest.files.length > maxPackFiles) throw StateError('too many files listed');

  var matching = 0;
  var bytes = 0;
  String? problem;
  final paths = <String>{};
  for (final file in manifest.files) {
    bytes += file.bytes;
    if (isSafePackPath(file.path)) paths.add(file.path);
    final issue = _fileProblem(dir, file);
    if (issue == null) {
      matching++;
    } else {
      problem ??= issue;
    }
  }
  return (matching: matching, bytes: bytes, paths: paths, problem: problem);
}

String? _fileProblem(String dir, PackFile file) {
  if (dir.isEmpty) throw ArgumentError.value(dir, 'dir', 'must not be empty');
  if (!isSafePackPath(file.path)) return 'unsafe ${file.path}';

  final onDisk = File(p.join(dir, p.joinAll(file.path.split('/'))));
  if (!onDisk.existsSync()) return 'missing ${file.path}';
  if (onDisk.lengthSync() != file.bytes) return 'changed ${file.path}';
  if ('${sha256.convert(onDisk.readAsBytesSync())}' != file.sha256) {
    return 'changed ${file.path}';
  }
  return null;
}

({int unexpected, String? problem}) _scanUnexpected(String dir, Set<String> listed) {
  if (dir.isEmpty) throw ArgumentError.value(dir, 'dir', 'must not be empty');
  if (listed.length > maxPackFiles) throw StateError('too many files listed');

  final List<FileSystemEntity> entries;
  try {
    entries = listBoundedSync(dir, _maxPackEntries);
  } on StateError catch (e) {
    // Past the cap at most half the entries can be listed files, so the
    // rest are extra: count the cap, never a full bar.
    return (unexpected: _maxPackEntries, problem: e.message);
  }
  var unexpected = 0;
  String? problem;
  for (final entity in entries) {
    if (entity is Directory) continue;
    final path = relativePosix(dir, entity.path);
    if (path == packManifestName && entity is File) continue;
    if (entity is Link || !listed.contains(path)) {
      unexpected++;
      problem ??= 'unexpected $path';
    }
  }
  return (unexpected: unexpected, problem: problem);
}

/// Every entry under [dir], links not followed: throws a [StateError] when
/// there are more than [maxEntries].
List<FileSystemEntity> listBoundedSync(String dir, int maxEntries) {
  final walk = walkBoundedSync(dir, maxEntries);
  if (walk.truncated) throw StateError('more than $maxEntries entries in $dir');
  return walk.entries;
}

/// Every entry under [dir], links not followed, one folder at a time. Stops
/// after [maxEntries] and says so.
({List<FileSystemEntity> entries, bool truncated}) walkBoundedSync(String dir, int maxEntries) {
  final root = Directory(dir);
  if (!root.existsSync()) throw StateError('no folder $dir');
  if (maxEntries < 1) throw ArgumentError.value(maxEntries, 'maxEntries');

  final entries = <FileSystemEntity>[];
  final folders = <Directory>[root];
  for (var next = 0; next < folders.length && next <= maxEntries; next++) {
    for (final entity in folders[next].listSync(followLinks: false)) {
      if (entries.length >= maxEntries) return (entries: entries, truncated: true);
      entries.add(entity);
      if (entity is Directory) folders.add(entity);
    }
  }
  return (entries: entries, truncated: false);
}

/// [path] below [dir], with forward slashes on every platform.
String relativePosix(String dir, String path) {
  final relative = p.relative(path, from: dir);
  if (relative.startsWith('..')) throw StateError('$path is outside $dir');
  return p.split(relative).join('/');
}
