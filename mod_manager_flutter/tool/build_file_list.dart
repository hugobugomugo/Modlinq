// Lists every file of a finished Flutter build with its sha256, for the
// app's "Check files".
//
//   dart run tool/build_file_list.dart --bundle <dir> --out <dir> [--platform <p>]
//
// Run from mod_manager_flutter/ after the build. The version comes from
// lib/core/app_version.dart, which CI stamps before building.

import 'dart:io';

import 'package:modlinq/core/app_version.dart';
import 'package:modlinq/integrity/app_file_list.dart';
import 'package:path/path.dart' as p;

/// Writes `modlinq-<version>-<platform>-files.json` for [bundleDir] into
/// [outDir].
File writeFileList({
  required String bundleDir,
  required String outDir,
  required String version,
  String? platform,
}) {
  if (outDir.isEmpty) {
    throw ArgumentError.value(outDir, 'outDir', 'must not be empty');
  }
  final list = buildFileListSync(bundleDir, version, platform ?? appPlatform());
  if (list.files.isEmpty) throw StateError('no files in $bundleDir');

  Directory(outDir).createSync(recursive: true);
  final name = appFileListName(list.version, list.platform);
  return File(p.join(outDir, name))..writeAsStringSync(list.encode());
}

String? _option(List<String> args, String name) {
  if (args.length > 8) throw ArgumentError('too many arguments');
  final at = args.indexOf(name);
  if (at < 0) return null;
  if (at + 1 >= args.length || args[at + 1].isEmpty) {
    throw ArgumentError('$name needs a value');
  }
  return args[at + 1];
}

void main(List<String> args) {
  try {
    final bundle = _option(args, '--bundle');
    final out = _option(args, '--out');
    if (bundle == null || out == null) {
      throw ArgumentError('--bundle and --out are required');
    }
    final file = writeFileList(
      bundleDir: bundle,
      outDir: out,
      version: appVersion,
      platform: _option(args, '--platform'),
    );
    stdout.writeln('${file.path}  ${file.lengthSync()} bytes');
  } on Object catch (e) {
    stderr.writeln('build_file_list: $e');
    exitCode = 1;
  }
}
