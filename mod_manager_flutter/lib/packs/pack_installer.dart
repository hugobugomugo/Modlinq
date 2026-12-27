import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../services/archive_service.dart';
import '../services/file_download.dart';
import 'pack_source.dart';
import 'pack_store.dart';

/// Asks a running pack install to stop. Main isolate only: a download
/// isolate gets the request through the control port it binds.
class PackCancel {
  bool _cancelled = false;
  bool _told = false;
  SendPort? _control;
  final Completer<void> _done = Completer<void>();

  bool get isCancelled => _cancelled;

  /// Completes on [cancel], for work that has no isolate to tell.
  Future<void> get done => _done.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _done.complete();
    final control = _control;
    if (control == null) return;
    control.send(true);
    _told = true;
  }

  /// Connects the download isolate's control port. An install cancelled
  /// before the isolate was up is told at once.
  void bindIsolate(SendPort control) {
    if (_control != null) unbindIsolate();
    _control = control;
    if (!_cancelled) return;
    control.send(true);
    _told = true;
  }

  /// Drops the control port once the install is over. A cancel that never
  /// reached the isolate is sent on the way out.
  void unbindIsolate() {
    final control = _control;
    if (control == null) return;
    _control = null;
    if (_cancelled && !_told) control.send(true);
  }
}

/// Thrown by [PackInstaller.install] when its [PackCancel] stopped it.
class PackCancelled implements Exception {
  final String key;

  const PackCancelled(this.key);

  @override
  String toString() => 'pack $key cancelled';
}

/// The download isolate's side of a [PackCancel]: it sends its control port
/// to [toMain] and remembers a `true` arriving on it.
class DownloadAbort {
  final ReceivePort _port = ReceivePort();
  final Completer<void> _done = Completer<void>();
  late final StreamSubscription<Object?> _listener;
  bool _requested = false;

  DownloadAbort(SendPort toMain) {
    _listener = _port.listen((message) {
      if (message != true) return;
      _requested = true;
      if (!_done.isCompleted) _done.complete();
    });
    toMain.send(_port.sendPort);
  }

  bool _closed = false;

  bool get requested => _requested;

  /// Completes when the cancel arrives, for `downloadFile`'s `abort`.
  Future<void> get done => _done.future;

  /// Throws an [Error], not an [Exception], so the download's reconnect
  /// handling lets it through.
  void throwIfRequested() {
    if (!_requested) return;
    throw StateError('cancelled');
  }

  void close() {
    if (_closed) return;
    if (_requested && !_done.isCompleted) _done.complete();
    _closed = true;
    unawaited(_listener.cancel());
    _port.close();
  }
}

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
  /// most once per whole percent. [cancel] stops it with [PackCancelled]
  /// at any point before the swap; once the swap started it runs to the end.
  Future<PackStatus> install(String key, {SendPort? progress, PackCancel? cancel}) async {
    final target = _store.dirOf(key);
    final staging = p.join(_store.root, '.staging-$key');
    final download = p.join(_store.root, '.download-$key.zip');
    if (p.dirname(target) != p.normalize(_store.root)) throw StateError('bad pack folder $target');

    final fromIsolate = ReceivePort();
    final listener = fromIsolate.listen((message) {
      if (message is SendPort) cancel?.bindIsolate(message);
      if (message is double) progress?.send(message);
    });
    try {
      final source = PackSource.local(_installDir, key, _appVersion) ?? await _remote(key);
      _stopIfCancelled(cancel, key);
      final _ = await Directory(_store.root).create(recursive: true);

      final zip = source.localZip ?? download;
      final digest = await _digest(key, source, zip, fromIsolate.sendPort, cancel);
      if (digest != source.expectedSha256) {
        throw StateError('checksum mismatch for ${source.fileName}');
      }

      final status = await _unpackInIsolate(zip, staging, key, _appVersion);
      _stopIfCancelled(cancel, key);
      if (status.state != PackState.ok) {
        throw StateError('pack $key failed verification: ${status.detail ?? status.state.name}');
      }

      _stopIfCancelled(cancel, key);
      await _store.swapIn(key, staging);
      return status;
    } finally {
      cancel?.unbindIsolate();
      await listener.cancel();
      fromIsolate.close();
      await _deleteQuietly(staging);
      await _deleteQuietly(download);
    }
  }

  /// Hashes the local zip or downloads the remote one. A download that
  /// failed because of a cancel is reported as [PackCancelled].
  Future<String> _digest(
    String key,
    PackSource source,
    String zip,
    SendPort toMain,
    PackCancel? cancel,
  ) async {
    if (zip.isEmpty) throw ArgumentError.value(zip, 'zip');
    if (key.isEmpty) throw ArgumentError.value(key, 'key');
    final url = source.url;
    final String digest;
    try {
      digest = url == null ? await _hashInIsolate(zip) : await _downloadInIsolate(url, zip, toMain);
    } on Object {
      if (cancel?.isCancelled ?? false) throw PackCancelled(key);
      rethrow;
    }
    _stopIfCancelled(cancel, key);
    return digest;
  }

  static void _stopIfCancelled(PackCancel? cancel, String key) {
    if (key.isEmpty) throw ArgumentError.value(key, 'key');
    if (cancel != null && cancel.isCancelled) throw PackCancelled(key);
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

  /// Runs the download on its own isolate. [toMain] gets the isolate's
  /// control port first, then 0..1 progress.
  static Future<String> _downloadInIsolate(String url, String path, SendPort toMain) {
    if (!url.startsWith('https://')) throw ArgumentError.value(url, 'url', 'https only');
    if (path.isEmpty) throw ArgumentError.value(path, 'path');
    return Isolate.run(() async {
      final abort = DownloadAbort(toMain);
      try {
        // One message per whole percent, so a covered window is not flooded.
        var percent = -1;
        await downloadFile(url, path, abort: abort.done, (value) {
          abort.throwIfRequested();
          final now = (value * 100).floor();
          if (now == percent) return;
          percent = now;
          toMain.send(value);
        });
        return '${await sha256.bind(File(path).openRead()).first}';
      } finally {
        abort.close();
      }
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
