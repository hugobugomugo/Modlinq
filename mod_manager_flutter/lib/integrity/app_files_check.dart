import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../packs/pack_installer.dart';
import '../packs/pack_manifest.dart';
import '../packs/pack_source.dart';
import '../packs/pack_store.dart';
import 'app_file_list.dart';
import 'file_scan.dart';
import 'integrity_finding.dart';

const Duration _timeout = Duration(seconds: 30);

/// Where versions before the game packs kept every game's files.
const String _assetsDir = 'data/flutter_assets/assets';

/// Whether the app was not built by a release: only those builds bring a
/// `packs/` folder. Their bytes never match what CI built.
bool isLocalBuild(String installDir) {
  if (installDir.isEmpty) {
    throw ArgumentError.value(installDir, 'installDir', 'must not be empty');
  }
  return Directory(p.join(installDir, 'packs')).existsSync();
}

/// The list this install is checked against, or [notChecked] with the reason
/// there is none. A local build only counts with the list in its `packs/`.
Future<({AppFileList? list, String? notChecked})> loadAppFileList({
  required String installDir,
  required String version,
  required String platform,
  required http.Client client,
}) async {
  final name = appFileListName(version, platform);
  final local = isLocalBuild(installDir);
  try {
    final list = local
        ? await _readLocal(p.join(installDir, 'packs', name))
        : await _download(client, name, version);
    if (list.version != version || list.platform != platform) {
      throw StateError('the file list is for ${list.version} ${list.platform}');
    }
    return (list: list, notChecked: null);
  } on Object catch (e) {
    return (list: null, notChecked: _reason(e));
  }
}

String _reason(Object error) => switch (error) {
  SocketException() ||
  TimeoutException() ||
  http.ClientException() => 'needs network',
  StateError(:final message) || HttpException(:final message) => message,
  FormatException(:final message) => 'the file list is damaged: $message',
  _ => '$error',
};

Future<AppFileList> _readLocal(String path) {
  if (!File(path).existsSync()) {
    throw StateError('this build ships no file list');
  }
  return Isolate.run(() => AppFileList.decode(File(path).readAsStringSync()));
}

Future<AppFileList> _download(
  http.Client client,
  String name,
  String version,
) async {
  final asset = await PackSource.releaseAsset(client, name, version);
  if (asset == null) throw StateError('release v$version has no file list');

  final res = await client
      .get(Uri.parse(asset.url), headers: const {'User-Agent': 'modlinq-packs'})
      .timeout(_timeout);
  if (res.statusCode != 200) {
    throw HttpException('the file list did not download: ${res.statusCode}');
  }
  return _decodeChecked(res.bodyBytes, asset.sha256);
}

Future<AppFileList> _decodeChecked(Uint8List bytes, String expected) {
  if (expected.length != 64) throw ArgumentError.value(expected, 'expected');
  return Isolate.run(() {
    if ('${sha256.convert(bytes)}' != expected) {
      throw StateError('the file list failed its sha256');
    }
    return AppFileList.decode(utf8.decode(bytes));
  });
}

/// Compares [installDir] with [list]. Files the list does not know are left
/// alone, except below the assets folder: older versions kept game files
/// there that must go. Runs on a background isolate and stops with a
/// [StateError] when cancelled through the port it sends to [toMain].
Future<List<IntegrityFinding>> checkAppFiles(
  String installDir,
  AppFileList list, {
  SendPort? toMain,
}) async {
  if (installDir.isEmpty) {
    throw ArgumentError.value(installDir, 'installDir', 'must not be empty');
  }
  if (list.files.isEmpty) throw StateError('the file list is empty');

  final abort = toMain == null ? null : DownloadAbort(toMain);
  try {
    var total = 0;
    for (final file in list.files) {
      total += file.bytes;
    }
    final meter = ProgressMeter(toMain, total);
    final findings = <IntegrityFinding>[];
    for (final file in list.files) {
      final kind = await _problemOf(installDir, file, abort, meter);
      if (kind == null) continue;
      findings.add(
        IntegrityFinding(IntegrityScope.app, kind, subject: file.path),
      );
    }
    return findings..addAll(_leftovers(installDir, list));
  } finally {
    abort?.close();
  }
}

Future<FindingKind?> _problemOf(
  String installDir,
  PackFile file,
  DownloadAbort? abort,
  ProgressMeter meter,
) async {
  if (!isSafePackPath(file.path)) throw StateError('unsafe ${file.path}');
  final path = pathBelow(installDir, file.path);
  final onDisk = File(path);
  if (!onDisk.existsSync()) {
    meter.add(file.bytes);
    return FindingKind.appMissing;
  }
  if (onDisk.lengthSync() != file.bytes) {
    meter.add(file.bytes);
    return FindingKind.appChanged;
  }
  try {
    final sum = await sha256OfFile(path, abort: abort, meter: meter);
    return sum == file.sha256 ? null : FindingKind.appChanged;
  } on FileSystemException {
    // Unreadable is as good as changed: only a fresh copy helps.
    return FindingKind.appChanged;
  }
}

List<IntegrityFinding> _leftovers(String installDir, AppFileList list) {
  final assets = pathBelow(installDir, _assetsDir);
  if (!Directory(assets).existsSync()) return const [];

  final listed = {for (final file in list.files) file.path};
  if (listed.length != list.files.length) throw StateError('path listed twice');
  final paths = [
    for (final entity in walkBoundedSync(assets, maxLeftoverEntries).entries)
      if (entity is! Directory) relativePosix(installDir, entity.path),
  ]..sort();
  return [
    for (final path in paths)
      if (!listed.contains(path))
        IntegrityFinding(
          IntegrityScope.app,
          FindingKind.appLeftover,
          subject: path,
        ),
  ];
}

/// The packs that need something, from what the pack check found.
List<IntegrityFinding> packFindings(Map<String, PackStatus> statuses) {
  final findings = <IntegrityFinding>[];
  for (final MapEntry(key: key, value: status) in statuses.entries) {
    final kind = switch (status.state) {
      PackState.ok => null,
      PackState.missing => FindingKind.packMissing,
      PackState.damaged => FindingKind.packDamaged,
      PackState.outdated => FindingKind.packOutdated,
    };
    if (kind == null) continue;
    findings.add(
      IntegrityFinding(
        IntegrityScope.app,
        kind,
        gameKey: key,
        detail: status.detail,
      ),
    );
  }
  return findings;
}
