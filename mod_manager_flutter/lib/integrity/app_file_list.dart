/// Which files one release of the app ships, shared by the app and
/// `tool/build_file_list.dart`. Plain Dart: the tool runs outside Flutter.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../packs/pack_manifest.dart';

/// Most files one install may list. A bundle holds about two dozen.
const int maxAppFiles = 10000;

const List<String> _platforms = ['linux-x64', 'windows-x64'];

/// A list left at the top of a bundle by an earlier build.
final RegExp _oldList = RegExp(r'^modlinq-[^/]+-files\.json$');

/// The platform part of the release file names.
String appPlatform({bool? windows}) =>
    (windows ?? Platform.isWindows) ? 'windows-x64' : 'linux-x64';

/// Release asset name of the file list for app [version] on [platform].
String appFileListName(String version, String platform) {
  if (version.isEmpty || version.contains('/') || version.contains(r'\')) {
    throw ArgumentError.value(version, 'version', 'not a version');
  }
  if (!_platforms.contains(platform)) {
    throw ArgumentError.value(platform, 'platform', 'not a platform');
  }
  return 'modlinq-$version-$platform-files.json';
}

/// Every file of the Flutter build output, by path relative to the folder
/// the executable sits in.
class AppFileList {
  final String version;
  final String platform;
  final List<PackFile> files;

  const AppFileList({
    required this.version,
    required this.platform,
    required this.files,
  });

  String encode() {
    if (version.isEmpty) throw StateError('file list without a version');
    if (files.length > maxAppFiles) throw StateError('too many files listed');
    return const JsonEncoder.withIndent(
      '  ',
    ).convert({'version': version, 'platform': platform, 'files': files});
  }

  /// Throws [FormatException] on anything malformed.
  static AppFileList decode(String json) {
    final Object? root = jsonDecode(json);
    if (root is! Map<String, dynamic>) {
      throw const FormatException('file list is not an object');
    }
    final version = root['version'];
    final platform = root['platform'];
    if (version is! String || version.isEmpty || version.length > 64) {
      throw const FormatException('file list version missing or invalid');
    }
    if (platform is! String || !_platforms.contains(platform)) {
      throw FormatException('file list for unknown platform $platform');
    }
    return AppFileList(
      version: version,
      platform: platform,
      files: PackFile.decodeList(root['files'], maxAppFiles),
    );
  }
}

/// Lists a finished build in [bundleDir] with sizes and sha256, sorted by
/// path. The `packs/` folder a local build puts next to it is left out:
/// packs carry their own manifests.
AppFileList buildFileListSync(
  String bundleDir,
  String version,
  String platform,
) {
  if (version.isEmpty) {
    throw ArgumentError.value(version, 'version', 'must not be empty');
  }
  if (!_platforms.contains(platform)) {
    throw ArgumentError.value(platform, 'platform', 'not a platform');
  }

  final files = <PackFile>[];
  for (final entity in listBoundedSync(bundleDir, maxAppFiles * 2)) {
    if (entity is Link) throw StateError('link in bundle: ${entity.path}');
    if (entity is! File) continue;

    final path = relativePosix(bundleDir, entity.path);
    if (path.startsWith('packs/') || _oldList.hasMatch(path)) continue;
    if (!isSafePackPath(path)) throw StateError('unsafe path: $path');

    final bytes = entity.readAsBytesSync();
    files.add(
      PackFile(
        path: path,
        bytes: bytes.length,
        sha256: '${sha256.convert(bytes)}',
      ),
    );
  }

  files.sort((a, b) => a.path.compareTo(b.path));
  return AppFileList(version: version, platform: platform, files: files);
}
