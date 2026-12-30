import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as path;

import '../packs/pack_installer.dart';
import 'archive_formats.dart';
import 'app_log.dart';

class ArchiveExtractionResult {
  final bool success;
  final String? error;
  final List<String>? extractedFolders;

  const ArchiveExtractionResult({
    required this.success,
    this.error,
    this.extractedFolders,
  });

  factory ArchiveExtractionResult.successResult(List<String> folders) =>
      ArchiveExtractionResult(
        success: true,
        extractedFolders: folders,
      );

  factory ArchiveExtractionResult.failure(String error) =>
      ArchiveExtractionResult(
        success: false,
        error: error,
      );
}

class ArchiveService {
  static bool isArchiveFile(String filePath) =>
      ArchiveFormats.isSupported(filePath);

  /// Whether a 7-Zip binary is present, which rar and 7z need.
  ///
  /// Lets callers hide those formats up front instead of letting the user pick
  /// a file that cannot be opened on this machine.
  static Future<bool> isExternalToolAvailable() async =>
      await _locate7Zip() != null;

  static Future<ArchiveExtractionResult> extractArchive({
    required File archiveFile,
    Directory? destinationDir,
    PackCancel? cancel,
  }) async {
    try {
      AppLog.debug('ArchiveService: extracting ${archiveFile.path}');

      final tempExtractDir = destinationDir ??
          await Directory.systemTemp.createTemp('zzz_archive_extract_');

      final error = await unpackInto(
        archiveFile: archiveFile,
        destination: tempExtractDir,
        cancel: cancel,
      );

      if (error != null) {
        AppLog.error('ArchiveService: error: $error');
        return ArchiveExtractionResult.failure(error);
      }

      final directories = await _prepareDirectoriesForImport(
        tempExtractDir,
        archiveFile,
      );

      if (directories.isEmpty) {
        AppLog.debug('ArchiveService: archive is empty');
        return ArchiveExtractionResult.failure('archive contains no mod folders');
      }

      AppLog.debug('ArchiveService: found ${directories.length} folders');
      return ArchiveExtractionResult.successResult(directories);
    } catch (e) {
      AppLog.error('ArchiveService: exception: $e');
      return ArchiveExtractionResult.failure('extraction failed: $e');
    }
  }

  /// Unpacks [archiveFile] into [destination], leaving the layout untouched.
  ///
  /// Returns null on success or the reason it failed. This is the one place
  /// that knows which format needs which unpacker, so the NTE library shares
  /// it instead of keeping a second, narrower list of its own.
  ///
  /// [cancel] stops a zip between two files and ends 7-Zip. A tarball, which
  /// has no such seam, runs to its end. Whatever was written stays: the caller
  /// drops [destination].
  static Future<String?> unpackInto({
    required File archiveFile,
    required Directory destination,
    PackCancel? cancel,
  }) async {
    final error = await _unpackRaw(archiveFile, destination, cancel);
    if (error != null) return error;

    try {
      final removed = await removeLinks(destination);
      if (removed > 0) {
        AppLog.warn('ArchiveService: dropped $removed symbolic link(s) '
            'from ${archiveFile.path}');
      }
      return null;
    } on FileSystemException catch (e) {
      return 'could not check unpacked files: ${e.message}';
    }
  }

  /// Most entries one unpacked archive may hold. Far past any mod; reaching
  /// it means the archive is broken or built to fill the disk.
  static const int _maxUnpackedEntries = 200000;

  /// Deletes every symbolic link under [destination] and returns how many
  /// there were. Their targets are never touched.
  ///
  /// Mods never need a link, and a link is how an archive reaches past the
  /// folder it was unpacked into: the library copy follows links, so one
  /// aimed at a home folder would pull that folder in. Recent 7-Zip refuses
  /// or rebases such links on its own; older versions restore them as is.
  static Future<int> removeLinks(Directory destination) async {
    if (!await destination.exists()) {
      throw FileSystemException('unpack folder is gone', destination.path);
    }

    final links = <Link>[];
    var seen = 0;
    await for (final entity
        in destination.list(recursive: true, followLinks: false)) {
      seen++;
      if (seen > _maxUnpackedEntries) {
        throw FileSystemException(
          'more than $_maxUnpackedEntries entries',
          destination.path,
        );
      }
      if (entity is Link) links.add(entity);
    }

    for (final link in links) {
      await link.delete();
    }
    return links.length;
  }

  static Future<String?> _unpackRaw(
    File archiveFile,
    Directory destination,
    PackCancel? cancel,
  ) async {
    final extension = ArchiveFormats.extensionOf(archiveFile.path);

    if (extension == 'zip') {
      AppLog.debug('ArchiveService: zip archive');
      final extracted = await _extractZip(archiveFile, destination, cancel);
      return extracted ? null : 'could not extract archive';
    }

    if (ArchiveFormats.isNative(archiveFile.path)) {
      AppLog.debug('ArchiveService: tar archive ($extension)');
      return (await _extractTar(archiveFile, destination)).error;
    }

    if (ArchiveFormats.needsExternalTool(archiveFile.path)) {
      AppLog.debug('ArchiveService: rar/7z archive');
      return (await _extractWith7Zip(archiveFile, destination, cancel)).error;
    }

    return 'archive format not supported';
  }

  /// Unpacks a zip on a background isolate.
  ///
  /// `ZipDecoder.decodeBytes` is synchronous CPU work over the whole archive.
  /// Running it on the UI isolate froze the window for as long as it took —
  /// seconds for the 200 MB packs the marketplace hands over.
  static Future<bool> _extractZip(
    File archiveFile,
    Directory destination,
    PackCancel? cancel,
  ) async {
    final fromIsolate = ReceivePort();
    final listener = fromIsolate.listen((control) {
      if (control is SendPort) cancel?.bindIsolate(control);
    });

    try {
      final extracted = await _unzipInIsolate(
        archiveFile.path,
        destination.path,
        fromIsolate.sendPort,
      );

      AppLog.debug('ArchiveService: zip extracted, files: $extracted');
      return true;
    } catch (e) {
      AppLog.error('ArchiveService: zip extraction failed: $e');
      return false;
    } finally {
      cancel?.unbindIsolate();
      await listener.cancel();
      fromIsolate.close();
    }
  }

  /// Static and fed only strings and a port, so the closure cannot drag
  /// anything unsendable along.
  static Future<int> _unzipInIsolate(
    String archivePath,
    String destinationPath,
    SendPort toMain,
  ) => Isolate.run(() async {
    final abort = DownloadAbort(toMain);
    try {
      var extracted = 0;
      for (final _ in _unzip(archivePath, destinationPath)) {
        extracted++;
        // Lets a cancel waiting on the port in.
        await Future<void>.delayed(Duration.zero);
        abort.throwIfRequested();
      }
      return extracted;
    } finally {
      abort.close();
    }
  });

  /// The actual unpacking, free of anything isolate-unfriendly.
  ///
  /// Returns how many files were written. Entries whose path would escape the
  /// destination are skipped rather than trusted.
  static int extractZipSync(String archivePath, String destinationPath) =>
      _unzip(archivePath, destinationPath).length;

  /// Unpacks as it is iterated and gives the path of each file it wrote.
  static Iterable<String> _unzip(
    String archivePath,
    String destinationPath,
  ) sync* {
    final bytes = File(archivePath).readAsBytesSync();
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);

    for (final file in archive) {
      final sanitizedPath = _sanitizeArchivePath(destinationPath, file.name);
      if (sanitizedPath == null) continue;

      if (file.isFile) {
        File(sanitizedPath)
          ..createSync(recursive: true)
          ..writeAsBytesSync(file.content as List<int>);
        yield sanitizedPath;
      } else {
        Directory(sanitizedPath).createSync(recursive: true);
      }
    }
  }

  /// Unpacks tar and the compressed tarballs, none of which need a tool.
  ///
  /// `extractFileToDisk` decides the codec from the file name, so the name has
  /// to survive: a mod called `Skin.tar.gz` must not reach here as `Skin.gz`.
  static Future<_ExtractionOutcome> _extractTar(
    File archiveFile,
    Directory destination,
  ) async {
    final archivePath = archiveFile.path;
    final destinationPath = destination.path;

    try {
      // Same reason as the zip path: the codecs are synchronous, so they run
      // where a stalled thread costs nothing.
      await Isolate.run(
        () => extractFileToDisk(archivePath, destinationPath),
      );
      AppLog.debug('ArchiveService: tar extraction ok');
      return const _ExtractionOutcome(true);
    } catch (e) {
      AppLog.error('ArchiveService: tar extraction failed: $e');
      return _ExtractionOutcome(false, 'could not extract archive: $e');
    }
  }

  static Future<_ExtractionOutcome> _extractWith7Zip(
    File archiveFile,
    Directory destination,
    PackCancel? cancel,
  ) async {
    final sevenZipPath = await _locate7Zip();
    if (sevenZipPath == null) {
      return _ExtractionOutcome(
        false,
        '7-zip not found. install 7-zip to extract rar/7z.',
      );
    }

    AppLog.debug('ArchiveService: using 7-zip: $sevenZipPath');

    final process = await Process.start(sevenZipPath, [
      'x',
      archiveFile.path,
      '-o${destination.path}',
      '-y',
    ]);
    // Closed, or an archive with a password waits for one forever.
    process.stdin.close().ignore();
    unawaited(cancel?.done.then((_) => process.kill(ProcessSignal.sigkill)));

    // Both pipes are read to their end: a full one blocks 7-Zip, and where 7z
    // is a wrapper script they stay open until the real one is gone too.
    final (_, stderr) = await (
      process.stdout.drain<void>(),
      process.stderr.transform(systemEncoding.decoder).join(),
    ).wait;

    if (await process.exitCode != 0) {
      final errorOutput = stderr.trim();
      AppLog.error('ArchiveService: 7-zip error: $errorOutput');
      return _ExtractionOutcome(
        false,
        errorOutput.isNotEmpty ? errorOutput : 'could not extract archive',
      );
    }

    AppLog.debug('ArchiveService: 7-zip extraction ok');
    return const _ExtractionOutcome(true);
  }

  static Future<String?> _locate7Zip() async {
    if (Platform.isWindows) {
      final whereResult = await Process.run('where', ['7z']);
      if (whereResult.exitCode == 0) {
        final lines = whereResult.stdout
            .toString()
            .split(RegExp(r'[\r\n]+'))
            .where((line) => line.trim().isNotEmpty);
        if (lines.isNotEmpty) {
          return lines.first.trim();
        }
      }

      final candidates = [
        path.join(
          Platform.environment['ProgramFiles'] ?? '',
          '7-Zip',
          '7z.exe',
        ),
        path.join(
          Platform.environment['ProgramFiles(x86)'] ?? '',
          '7-Zip',
          '7z.exe',
        ),
      ];

      for (final candidate in candidates) {
        if (candidate.trim().isEmpty) continue;
        final file = File(candidate);
        if (await file.exists()) {
          return file.path;
        }
      }
      return null;
    }

    if (Platform.isLinux || Platform.isMacOS) {
      final commands = ['7z', '7za', '7zr'];
      for (final command in commands) {
        try {
          final whichResult = await Process.run('which', [command]);
          if (whichResult.exitCode == 0) {
            final pathResult = whichResult.stdout
                .toString()
                .split(RegExp(r'[\r\n]+'))
                .firstWhere((line) => line.trim().isNotEmpty, orElse: () => '')
                .trim();
            if (pathResult.isNotEmpty) {
              return pathResult;
            }
          }
        } catch (_) {
          continue;
        }
      }
    }

    return null;
  }

  /// Folder names the library hides when it scans, so importing them only
  /// creates clutter nobody can see.
  ///
  /// `__MACOSX` rides along in every archive packed on a Mac. A marketplace
  /// install names the first folder it imports after the store page, so a
  /// junk folder coming back first is enough to leave the real mod under
  /// whatever the uploader called it.
  static bool isJunkFolder(String name) =>
      name.startsWith('.') || name.startsWith('__');

  /// Files a mod reads, as opposed to a readme or a preview picture that
  /// often sits next to the mod folders of a multi-mod archive.
  static const Set<String> _sideFileExtensions = {
    '.txt', '.md', '.url', '.html', '.htm', '.pdf', '.rtf', '.png', '.jpg',
    '.jpeg', '.webp', '.gif', '.bmp', '.ico', '.lnk',
  };

  /// Whether [entries] hold a file at the top that the mod itself needs.
  static bool hasLooseModFiles(List<FileSystemEntity> entries) {
    if (entries.length > 100000) throw ArgumentError('too many entries');
    for (final entry in entries) {
      if (entry is! File) continue;
      final ext = path.extension(entry.path).toLowerCase();
      if (!_sideFileExtensions.contains(ext)) return true;
    }
    return false;
  }

  /// Moves [entries] into one folder named after [archiveFile].
  ///
  /// They go through a hidden folder first, so a subfolder that already has
  /// the archive's name cannot collide with the wrapper.
  static Future<String> _wrapAll(
    Directory extractDir,
    File archiveFile,
    List<FileSystemEntity> entries,
  ) async {
    if (entries.isEmpty) throw ArgumentError.value(entries, 'entries');
    final baseName = ArchiveFormats.baseNameOf(archiveFile.path);
    if (baseName.isEmpty) throw StateError('archive has no name');

    final staging = Directory(path.join(extractDir.path, '.modlinq-wrap'));
    await staging.create(recursive: true);
    for (final entity in entries) {
      await entity.rename(path.join(staging.path, path.basename(entity.path)));
    }

    final wrapper = await staging.rename(path.join(extractDir.path, baseName));
    return wrapper.path;
  }

  static Future<List<String>> _prepareDirectoriesForImport(
    Directory extractDir,
    File archiveFile,
  ) async {
    for (final entry in extractDir.listSync().whereType<Directory>()) {
      if (isJunkFolder(path.basename(entry.path))) {
        entry.deleteSync(recursive: true);
      }
    }

    final entries = extractDir.listSync();
    final directories = <String>[];

    if (entries.isEmpty) {
      return directories;
    }

    // Sorted, because the order the file system happens to list them in
    // otherwise decides which folder an install names after the store page.
    final dirEntries = entries.whereType<Directory>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));

    // Loose mod files next to subfolders are one mod whose ini points into
    // those subfolders. Taking only the subfolders lost the ini and split
    // Textures, Buffers and res into cards of their own.
    if (dirEntries.isEmpty || hasLooseModFiles(entries)) {
      directories.add(await _wrapAll(extractDir, archiveFile, entries));
      return directories;
    }

    for (final dir in dirEntries) {
      directories.add(dir.path);
    }

    return directories;
  }

  /// Zips packed on Windows often separate folders with `\`. Left alone on
  /// Linux, that turns `Skin_P\Skin_P.utoc` into one file whose name holds a
  /// backslash, which Wine and the game cannot see.
  static String? _sanitizeArchivePath(String base, String relativePath) {
    if (base.isEmpty || relativePath.isEmpty) return null;
    final normalized = path.normalize(relativePath.replaceAll('\\', '/'));
    if (normalized.contains('..')) {
      return null;
    }
    final fullPath = path.join(base, normalized);
    if (!path.isWithin(base, fullPath)) {
      return null;
    }
    return fullPath;
  }
}

class _ExtractionOutcome {
  final bool success;
  final String? error;

  const _ExtractionOutcome(this.success, [this.error]);
}
