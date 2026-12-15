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
      'files': [
        for (final file in files)
          {'path': file.path, 'bytes': file.bytes, 'sha256': file.sha256},
      ],
    });
  }

  /// Reads a manifest, throwing [FormatException] on anything malformed:
  /// a pack is only trusted when every field is exactly what it should be.
  static PackManifest decode(String json) {
    final Object? root = jsonDecode(json);
    if (root is! Map<String, dynamic>) throw const FormatException('manifest is not an object');

    final key = root['key'];
    final version = root['version'];
    final files = root['files'];
    if (key is! String || !_keyPattern.hasMatch(key)) {
      throw const FormatException('manifest key missing or invalid');
    }
    if (version is! String || version.isEmpty || version.length > 64) {
      throw const FormatException('manifest version missing or invalid');
    }
    if (files is! List || files.length > maxPackFiles) {
      throw const FormatException('manifest files missing or too many');
    }

    final seen = <String>{};
    final decoded = <PackFile>[];
    for (final Object? entry in files) {
      final file = _decodeFile(entry);
      if (!seen.add(file.path)) throw FormatException('duplicate ${file.path}');
      decoded.add(file);
    }
    return PackManifest(key: key, version: version, files: decoded);
  }

  static PackFile _decodeFile(Object? entry) {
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
  for (final entity in _listBounded(dir)) {
    if (entity is Link) throw StateError('link in pack: ${entity.path}');
    if (entity is! File) continue;

    final path = _relativePosix(dir, entity.path);
    if (path == packManifestName) continue;
    if (!isSafePackPath(path)) throw StateError('unsafe path in pack: $path');
    if (files.length >= maxPackFiles) throw StateError('more than $maxPackFiles files in $dir');

    final bytes = entity.readAsBytesSync();
    files.add(PackFile(path: path, bytes: bytes.length, sha256: '${sha256.convert(bytes)}'));
  }

  files.sort((a, b) => a.path.compareTo(b.path));
  return PackManifest(key: key, version: version, files: files);
}

/// Null when [dir] holds exactly what [manifest] lists (plus the manifest
/// itself), else the first problem: `missing <path>`, `changed <path>` or
/// `unexpected <path>`.
String? checkDirSync(String dir, PackManifest manifest) {
  if (!Directory(dir).existsSync()) return 'missing $dir';
  if (manifest.files.length > maxPackFiles) return 'too many files listed';

  final listed = <String>{};
  for (final file in manifest.files) {
    if (!isSafePackPath(file.path)) return 'unsafe ${file.path}';
    listed.add(file.path);

    final onDisk = File(p.join(dir, p.joinAll(file.path.split('/'))));
    if (!onDisk.existsSync()) return 'missing ${file.path}';
    if (onDisk.lengthSync() != file.bytes) return 'changed ${file.path}';
    if ('${sha256.convert(onDisk.readAsBytesSync())}' != file.sha256) {
      return 'changed ${file.path}';
    }
  }

  final List<FileSystemEntity> entries;
  try {
    entries = _listBounded(dir);
  } on StateError catch (e) {
    return e.message;
  }
  for (final entity in entries) {
    if (entity is Directory) continue;
    final path = _relativePosix(dir, entity.path);
    if (path == packManifestName && entity is File) continue;
    if (entity is Link || !listed.contains(path)) return 'unexpected $path';
  }
  return null;
}

List<FileSystemEntity> _listBounded(String dir) {
  final root = Directory(dir);
  if (!root.existsSync()) throw StateError('no folder $dir');

  final entries = root.listSync(recursive: true, followLinks: false);
  if (entries.length > _maxPackEntries) {
    throw StateError('more than $_maxPackEntries entries in $dir');
  }
  return entries;
}

String _relativePosix(String dir, String path) {
  final relative = p.relative(path, from: dir);
  if (relative.startsWith('..')) throw StateError('$path is outside $dir');
  return p.split(relative).join('/');
}
