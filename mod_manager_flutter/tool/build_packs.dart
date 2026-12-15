// Builds one zip per game from packs/<key>/ plus SHA256SUMS.txt.
//
//   dart run tool/build_packs.dart [--out <dir>]
//
// Run from mod_manager_flutter/. The version comes from
// lib/core/app_version.dart, which CI stamps before building.

import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:modlinq/packs/pack_contents.dart';
import 'package:modlinq/packs/pack_manifest.dart';
import 'package:path/path.dart' as p;

const String _defaultOut = 'build/packs';
const String _versionFile = 'lib/core/app_version.dart';
const String _packsRoot = 'packs';

/// Zips `<packsRoot>/<key>/` for every pack key into [outDir] and writes
/// `SHA256SUMS.txt` beside them. A missing folder gives an empty pack.
/// Returns the zips in pack-key order.
List<File> buildPacks({
  required String packsRoot,
  required String outDir,
  required String version,
}) {
  if (version.isEmpty) throw ArgumentError.value(version, 'version', 'must not be empty');
  if (outDir.isEmpty) throw ArgumentError.value(outDir, 'outDir', 'must not be empty');

  Directory(outDir).createSync(recursive: true);
  final zips = <File>[];
  final sums = StringBuffer();
  for (final key in packKeys) {
    final zip = _buildOne(p.join(packsRoot, key), outDir, key, version);
    final digest = sha256.convert(zip.readAsBytesSync());
    sums.writeln('$digest  ${p.basename(zip.path)}');
    zips.add(zip);
  }

  File(p.join(outDir, packSumsName)).writeAsStringSync(sums.toString());
  if (zips.length != packKeys.length) throw StateError('built ${zips.length} packs');
  return zips;
}

File _buildOne(String source, String outDir, String key, String version) {
  final manifest = Directory(source).existsSync()
      ? buildManifestSync(source, key, version)
      : PackManifest(key: key, version: version, files: const []);
  if (manifest.files.length > maxPackFiles) throw StateError('pack $key too large');

  final zipPath = p.join(outDir, packZipName(version, key));
  final encoder = ZipFileEncoder()..create(zipPath);
  try {
    for (final file in manifest.files) {
      final onDisk = File(p.join(source, p.joinAll(file.path.split('/'))));
      encoder.addArchiveFile(ArchiveFile.bytes(file.path, onDisk.readAsBytesSync()));
    }
    encoder.addArchiveFile(ArchiveFile.string(packManifestName, manifest.encode()));
  } finally {
    encoder.closeSync();
  }

  final zip = File(zipPath);
  if (!zip.existsSync()) throw StateError('zip for $key was not written');
  return zip;
}

String _readVersion() {
  final file = File(_versionFile);
  if (!file.existsSync()) throw StateError('run from mod_manager_flutter/: no $_versionFile');

  final match = RegExp(r"appVersion = '([^']+)'").firstMatch(file.readAsStringSync());
  final version = match?.group(1);
  if (version == null || version.isEmpty) throw StateError('no appVersion in $_versionFile');
  return version;
}

String _outDir(List<String> args) {
  if (args.length > 8) throw ArgumentError('too many arguments');
  final at = args.indexOf('--out');
  if (at < 0) return _defaultOut;
  if (at + 1 >= args.length || args[at + 1].isEmpty) {
    throw ArgumentError('--out needs a folder');
  }
  return args[at + 1];
}

void main(List<String> args) {
  try {
    final version = _readVersion();
    final outDir = _outDir(args);
    final zips = buildPacks(packsRoot: _packsRoot, outDir: outDir, version: version);
    for (final zip in zips) {
      stdout.writeln('${zip.path}  ${zip.lengthSync()} bytes');
    }
    stdout.writeln(p.join(outDir, packSumsName));
  } on Object catch (e) {
    stderr.writeln('build_packs: $e');
    exitCode = 1;
  }
}
