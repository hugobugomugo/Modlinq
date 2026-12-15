import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../services/archive_service.dart';
import '../services/file_download.dart';
import 'pack_source.dart';
import 'pack_store.dart';

/// Fetches, checks and installs one game pack.
///
/// The installed pack is only touched by the final swap: a dead download, a
/// wrong checksum or a pack that fails verification leaves it as it was, and
/// every path out removes the staging folder and the download.
class PackInstaller {
  final PackStore _store;
  final String _installDir;
  final String _appVersion;
  final http.Client? _client;

  PackInstaller({
    required PackStore store,
    required String installDir,
    required String appVersion,
    http.Client? client,
  }) : _store = store,
       _installDir = installDir,
       _appVersion = appVersion,
       _client = client {
    if (installDir.isEmpty) throw ArgumentError.value(installDir, 'installDir');
    if (appVersion.isEmpty) throw ArgumentError.value(appVersion, 'appVersion');
  }

  /// Installs [key]'s pack. [progress] gets 0..1 while a download runs, at
  /// most once per whole percent.
  Future<PackStatus> install(String key, {SendPort? progress}) async {
    final target = _store.dirOf(key);
    final staging = p.join(_store.root, '.staging-$key');
    final download = p.join(_store.root, '.download-$key.zip');
    if (p.dirname(target) != p.normalize(_store.root)) throw StateError('bad pack folder $target');

    try {
      final source = PackSource.local(_installDir, key, _appVersion) ?? await _remote(key);
      final _ = await Directory(_store.root).create(recursive: true);

      final zip = source.localZip ?? download;
      final url = source.url;
      final digest = url == null
          ? await _hashInIsolate(zip)
          : await _downloadInIsolate(url, zip, progress);
      if (digest != source.expectedSha256) {
        throw StateError('checksum mismatch for ${source.fileName}');
      }

      final status = await _unpackInIsolate(zip, staging, key, _appVersion);
      if (status.state != PackState.ok) {
        throw StateError('pack $key failed verification: ${status.detail ?? status.state.name}');
      }

      await _store.swapIn(key, staging);
      return const PackStatus(PackState.ok);
    } finally {
      await _deleteQuietly(staging);
      await _deleteQuietly(download);
    }
  }

  Future<PackSource> _remote(String key) async {
    final injected = _client;
    if (injected != null) return PackSource.remote(injected, key, _appVersion);

    final client = http.Client();
    try {
      return await PackSource.remote(client, key, _appVersion);
    } finally {
      client.close();
    }
  }

  static Future<void> _deleteQuietly(String path) async {
    if (path.isEmpty) throw ArgumentError.value(path, 'path');
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    try {
      final _ = type == FileSystemEntityType.directory
          ? await Directory(path).delete(recursive: true)
          : await File(path).delete();
    } on FileSystemException {
      // removeLeftovers sweeps it on the next start.
    }
  }

  static Future<String> _hashInIsolate(String path) {
    if (path.isEmpty) throw ArgumentError.value(path, 'path');
    if (!File(path).existsSync()) throw StateError('no zip at $path');
    return Isolate.run(() async => '${await sha256.bind(File(path).openRead()).first}');
  }

  static Future<String> _downloadInIsolate(String url, String path, SendPort? port) {
    if (!url.startsWith('https://')) throw ArgumentError.value(url, 'url', 'https only');
    if (path.isEmpty) throw ArgumentError.value(path, 'path');
    return Isolate.run(() async {
      // One message per whole percent, so a covered window is not flooded.
      var percent = -1;
      await downloadFile(url, path, (value) {
        final now = (value * 100).floor();
        if (now == percent) return;
        percent = now;
        port?.send(value);
      });
      return '${await sha256.bind(File(path).openRead()).first}';
    });
  }

  static Future<PackStatus> _unpackInIsolate(
    String zip,
    String staging,
    String key,
    String version,
  ) {
    if (zip.isEmpty || staging.isEmpty) throw ArgumentError('zip and staging must be set');
    if (key.isEmpty || version.isEmpty) throw ArgumentError('key and version must be set');
    return Isolate.run(() async {
      final dir = Directory(staging);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);

      final _ = ArchiveService.extractZipSync(zip, staging);
      final _ = await ArchiveService.removeLinks(dir);
      return PackStore.verifyDirSync(staging, key, version);
    });
  }
}
