import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/packs/pack_installer.dart';
import 'package:modlinq/services/archive_service.dart';

import 'nte_mod_library_archive_test.dart' show locateSevenZip;

void main() {
  final sevenZip = locateSevenZip();
  final noSevenZip = sevenZip == null ? '7-Zip is not installed here' : null;
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('archive_service_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  /// A one-folder mod, the shape the importer expects to find in an archive.
  Archive modArchive() => Archive()
    ..add(ArchiveFile.string('CoolSkin/mod.ini', '[Constants]'))
    ..add(ArchiveFile.string('CoolSkin/texture.dds', 'pixels'));

  List<int> tarBytes() => TarEncoder().encodeBytes(modArchive());

  File fixture(String name, List<int> bytes) =>
      File(p.join(tmp.path, name))..writeAsBytesSync(bytes);

  Future<ArchiveExtractionResult> extract(File archiveFile) {
    final destination = Directory(p.join(tmp.path, 'out'))
      ..createSync(recursive: true);
    return ArchiveService.extractArchive(
      archiveFile: archiveFile,
      destinationDir: destination,
    );
  }

  /// Asserts the mod folder and both payload files landed on disk.
  void expectModExtracted(ArchiveExtractionResult result) {
    expect(result.error, isNull);
    expect(result.success, isTrue);
    expect(result.extractedFolders, hasLength(1));

    final folder = result.extractedFolders!.single;
    expect(p.basename(folder), 'CoolSkin');
    expect(File(p.join(folder, 'mod.ini')).existsSync(), isTrue);
    expect(File(p.join(folder, 'texture.dds')).existsSync(), isTrue);
  }

  test('extracts a zip archive', () async {
    final file = fixture('Skin.zip', ZipEncoder().encodeBytes(modArchive()));

    expectModExtracted(await extract(file));
  });

  test('a zip written with Windows separators unpacks into folders', () {
    final windows = Archive()
      ..add(ArchiveFile.string('Skin_P\\Skin_P.utoc', 'toc'))
      ..add(ArchiveFile.string('..\\escape.pak', 'out'));
    final file = fixture('Skin.zip', ZipEncoder().encodeBytes(windows));
    final out = Directory(p.join(tmp.path, 'out'))..createSync();

    final written = ArchiveService.extractZipSync(file.path, out.path);

    expect(written, 1);
    expect(File(p.join(out.path, 'Skin_P', 'Skin_P.utoc')).existsSync(), isTrue);
    expect(
      out.listSync(recursive: true).where((e) => e.path.contains('\\')),
      isEmpty,
    );
    expect(File(p.join(tmp.path, 'escape.pak')).existsSync(), isFalse);
  });

  test('extracts a plain tar archive', () async {
    final file = fixture('Skin.tar', tarBytes());

    expectModExtracted(await extract(file));
  });

  test('extracts a gzip-compressed tarball', () async {
    final file = fixture('Skin.tar.gz', GZipEncoder().encodeBytes(tarBytes()));

    expectModExtracted(await extract(file));
  });

  test('extracts a bzip2-compressed tarball', () async {
    final file = fixture('Skin.tar.bz2', BZip2Encoder().encodeBytes(tarBytes()));

    expectModExtracted(await extract(file));
  });

  test('extracts an xz-compressed tarball', () async {
    final file = fixture('Skin.tar.xz', XZEncoder().encodeBytes(tarBytes()));

    expectModExtracted(await extract(file));
  });

  test('extracts a .tgz shorthand tarball', () async {
    final file = fixture('Skin.tgz', GZipEncoder().encodeBytes(tarBytes()));

    expectModExtracted(await extract(file));
  });

  test('wraps loose archive entries in a folder named after the archive', () async {
    final loose = Archive()..add(ArchiveFile.string('mod.ini', '[Constants]'));
    final file = fixture('LooseSkin.tar', TarEncoder().encodeBytes(loose));

    final result = await extract(file);

    expect(result.success, isTrue);
    final folder = result.extractedFolders!.single;
    expect(p.basename(folder), 'LooseSkin');
    expect(File(p.join(folder, 'mod.ini')).existsSync(), isTrue);
  });

  test('an ini next to subfolders keeps the whole archive as one mod', () async {
    final archive = Archive()
      ..add(ArchiveFile.string('JK.ini', '[TextureOverride]'))
      ..add(ArchiveFile.string('Buffers/body.buf', 'verts'))
      ..add(ArchiveFile.string('Textures/skin.dds', 'pixels'))
      ..add(ArchiveFile.string('res/shader.hlsl', 'code'));
    final file = fixture('JK.zip', ZipEncoder().encodeBytes(archive));

    final result = await extract(file);

    expect(result.success, isTrue);
    final folder = result.extractedFolders!.single;
    expect(p.basename(folder), 'JK');
    expect(File(p.join(folder, 'JK.ini')).existsSync(), isTrue);
    expect(File(p.join(folder, 'Buffers', 'body.buf')).existsSync(), isTrue);
    expect(File(p.join(folder, 'Textures', 'skin.dds')).existsSync(), isTrue);
    expect(File(p.join(folder, 'res', 'shader.hlsl')).existsSync(), isTrue);
  });

  test('a readme next to two mod folders still gives two mods', () async {
    final archive = Archive()
      ..add(ArchiveFile.string('README.txt', 'pick one'))
      ..add(ArchiveFile.string('preview.png', 'png'))
      ..add(ArchiveFile.string('Blue/mod.ini', '[Constants]'))
      ..add(ArchiveFile.string('Red/mod.ini', '[Constants]'));
    final file = fixture('Colors.zip', ZipEncoder().encodeBytes(archive));

    final result = await extract(file);

    expect(result.success, isTrue);
    expect(result.extractedFolders!.map(p.basename), ['Blue', 'Red']);
  });

  test('names the wrapper folder without leaving .tar in it', () async {
    final loose = Archive()..add(ArchiveFile.string('mod.ini', '[Constants]'));
    final tar = TarEncoder().encodeBytes(loose);
    final file = fixture('LooseSkin.tar.gz', GZipEncoder().encodeBytes(tar));

    final result = await extract(file);

    expect(p.basename(result.extractedFolders!.single), 'LooseSkin');
  });

  group('unpackInto', () {
    test('unpacks straight into the destination without wrapping', () async {
      final tar = TarEncoder().encodeBytes(modArchive());
      final file = fixture('Skin.tar.gz', GZipEncoder().encodeBytes(tar));
      final destination = Directory(p.join(tmp.path, 'raw'))
        ..createSync(recursive: true);

      final error = await ArchiveService.unpackInto(
        archiveFile: file,
        destination: destination,
      );

      expect(error, isNull);
      expect(
        File(p.join(destination.path, 'CoolSkin', 'mod.ini')).existsSync(),
        isTrue,
      );
    });

    test('returns the reason when the archive cannot be read', () async {
      final file = fixture('Skin.tar.gz', [1, 2, 3]);
      final destination = Directory(p.join(tmp.path, 'raw'))
        ..createSync(recursive: true);

      final error = await ArchiveService.unpackInto(
        archiveFile: file,
        destination: destination,
      );

      expect(error, isNotNull);
    });

    test('names an unsupported format as the reason', () async {
      final file = fixture('Skin.pak', [1, 2, 3]);
      final destination = Directory(p.join(tmp.path, 'raw'))
        ..createSync(recursive: true);

      final error = await ArchiveService.unpackInto(
        archiveFile: file,
        destination: destination,
      );

      expect(error, contains('not supported'));
    });
  });

  group('a cancelled unpack', () {
    /// Many files, so there is a middle to stop in.
    Archive bigArchive() {
      final archive = Archive();
      for (var i = 0; i < 3000; i++) {
        archive.add(ArchiveFile.bytes('Skin/$i.dds', List.filled(20000, i % 251)));
      }
      return archive;
    }

    int filesIn(Directory dir) => dir.listSync(recursive: true).whereType<File>().length;

    test('stops a zip between two files', () async {
      final file = fixture('Skin.zip', ZipEncoder().encodeBytes(bigArchive()));
      final destination = Directory(p.join(tmp.path, 'raw'))..createSync();
      final cancel = PackCancel();

      final pending = ArchiveService.unpackInto(
        archiveFile: file,
        destination: destination,
        cancel: cancel,
      );
      for (var i = 0; i < 5000 && destination.listSync().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      cancel.cancel();

      expect(await pending, isNotNull);
      expect(filesIn(destination), lessThan(3000));
    });

    test('that was cancelled before it began writes next to nothing', () async {
      final file = fixture('Skin.zip', ZipEncoder().encodeBytes(bigArchive()));
      final destination = Directory(p.join(tmp.path, 'raw'))..createSync();
      final cancel = PackCancel()..cancel();

      final error = await ArchiveService.unpackInto(
        archiveFile: file,
        destination: destination,
        cancel: cancel,
      );

      expect(error, isNotNull);
      expect(filesIn(destination), lessThan(100));
    });

    test('ends the 7-Zip process', () async {
      final file = fixture('Skin.zip', ZipEncoder().encodeBytes(bigArchive()));
      final packed = p.join(tmp.path, 'Skin.7z');
      final source = Directory(p.join(tmp.path, 'source'))..createSync();
      final _ = ArchiveService.extractZipSync(file.path, source.path);
      expect(
        Process.runSync(sevenZip!, ['a', '-mx=1', packed, source.path]).exitCode,
        0,
      );
      final destination = Directory(p.join(tmp.path, 'raw'))..createSync();
      final cancel = PackCancel()..cancel();

      final error = await ArchiveService.unpackInto(
        archiveFile: File(packed),
        destination: destination,
        cancel: cancel,
      );

      expect(error, isNotNull);
      expect(filesIn(destination), lessThan(3000));
    }, skip: noSevenZip);

    test('one that is never cancelled unpacks everything', () async {
      final file = fixture('Skin.zip', ZipEncoder().encodeBytes(bigArchive()));
      final destination = Directory(p.join(tmp.path, 'raw'))..createSync();

      final error = await ArchiveService.unpackInto(
        archiveFile: file,
        destination: destination,
        cancel: PackCancel(),
      );

      expect(error, isNull);
      expect(filesIn(destination), 3000);
    });
  });

  test('a 7z with a password fails instead of waiting for one', () async {
    final plain = fixture('mod.ini', [1, 2, 3]);
    final packed = p.join(tmp.path, 'Skin.7z');
    expect(
      Process.runSync(sevenZip!, ['a', '-psecret', packed, plain.path]).exitCode,
      0,
    );

    final result = await extract(File(packed)).timeout(const Duration(seconds: 20));

    expect(result.success, isFalse);
  }, skip: noSevenZip);

  test('fails for a file that is not an archive', () async {
    final file = fixture('Skin.pak', [1, 2, 3]);

    final result = await extract(file);

    expect(result.success, isFalse);
    expect(result.error, isNotNull);
  });

  test('fails gracefully on a corrupt rar instead of throwing', () async {
    final file = fixture('Skin.rar', [1, 2, 3]);

    final result = await extract(file);

    expect(result.success, isFalse);
    expect(result.error, isNotNull);
  });

  /// A file outside every unpack folder, which no archive may reach.
  File outsideSecret() =>
      File(p.join(tmp.path, 'outside', 'secret.txt'))
        ..createSync(recursive: true)
        ..writeAsStringSync('private');

  group('removeLinks', () {
    test('drops links at any depth and leaves their targets alone', () async {
      final secret = outsideSecret();
      final out = Directory(p.join(tmp.path, 'out'));
      final ini = File(p.join(out.path, 'Mod', 'mod.ini'))
        ..createSync(recursive: true);
      Link(p.join(out.path, 'Mod', 'escape')).createSync(secret.parent.path);
      Link(p.join(out.path, 'TopLink')).createSync(secret.parent.path);

      expect(await ArchiveService.removeLinks(out), 2);

      expect(
        out.listSync(recursive: true, followLinks: false).whereType<Link>(),
        isEmpty,
      );
      expect(ini.existsSync(), isTrue);
      expect(secret.readAsStringSync(), 'private');
    });

    test('refuses a folder that is not there', () {
      expect(
        ArchiveService.removeLinks(Directory(p.join(tmp.path, 'missing'))),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  test('a 7z holding a link out of its folder imports without it', () async {
    final secret = outsideSecret();
    final src = Directory(p.join(tmp.path, 'src', 'Mod'))
      ..createSync(recursive: true);
    File(p.join(src.path, 'mod.ini')).writeAsStringSync('[Constants]');
    Link(p.join(src.path, 'escape')).createSync(secret.parent.path);

    final archivePath = p.join(tmp.path, 'Evil.7z');
    final packed = Process.runSync(
      sevenZip!,
      ['a', '-snl', archivePath, 'Mod'],
      workingDirectory: src.parent.path,
    );
    expect(packed.exitCode, 0, reason: '${packed.stderr}');

    final result = await extract(File(archivePath));

    expect(result.error, isNull);
    final folder = Directory(result.extractedFolders!.single);
    expect(
      folder.listSync(recursive: true, followLinks: false).whereType<Link>(),
      isEmpty,
    );
    expect(File(p.join(folder.path, 'mod.ini')).existsSync(), isTrue);
    expect(secret.readAsStringSync(), 'private');
  }, skip: noSevenZip);
}
