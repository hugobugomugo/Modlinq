import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/services/archive_service.dart';
import 'package:modlinq/services/marketplace_installer.dart';

/// A 3DMigoto install has to end up under the title the marketplace tab
/// showed: the library name is the folder name, so whatever the uploader
/// called the folder is what the mods tab would otherwise display.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  String folder(String name) {
    final dir = Directory(p.join(tmp.path, name))..createSync(recursive: true);
    File(p.join(dir.path, 'mod.ini')).writeAsStringSync('[Constants]');
    return dir.path;
  }

  List<String> namesOf(List<String> paths) =>
      paths.map(p.basename).toList();

  setUp(() => tmp = Directory.systemTemp.createTempSync('staging_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('staging a marketplace install', () {
    test('the mod folder is renamed to the store title', () {
      final staged = MarketplaceInstaller.stageForLibrary(
        [folder('YamatoSkin_v2_FINAL')],
        'Yamato Summer Outfit',
        {},
      );

      expect(namesOf(staged), ['Yamato Summer Outfit']);
      expect(
        File(p.join(staged.single, 'mod.ini')).existsSync(),
        isTrue,
        reason: 'the folder is moved, not copied empty',
      );
    });

    test('extra folders keep their own name behind the title', () {
      final staged = MarketplaceInstaller.stageForLibrary(
        [folder('Default'), folder('Blue'), folder('Red')],
        'Yamato Summer Outfit',
        {},
      );

      // One title cannot name three folders, but all three still say which
      // mod they belong to.
      expect(namesOf(staged), [
        'Yamato Summer Outfit',
        'Yamato Summer Outfit - Blue',
        'Yamato Summer Outfit - Red',
      ]);
    });

    test('a title the library already holds does not collide', () {
      final staged = MarketplaceInstaller.stageForLibrary(
        [folder('pack')],
        'Yamato Summer Outfit',
        {'Yamato Summer Outfit'},
      );

      expect(namesOf(staged), ['Yamato Summer Outfit (2)']);
    });

    test('a title made only of illegal characters falls back', () {
      final staged = MarketplaceInstaller.stageForLibrary(
        [folder('YamatoSkin')],
        '???',
        {},
      );

      expect(namesOf(staged), ['YamatoSkin']);
    });
  });

  group('extracting a marketplace archive', () {
    /// Writes a zip holding one file per path given.
    File archive(String name, List<String> entries) {
      final zip = Archive();
      for (final entry in entries) {
        zip.addFile(ArchiveFile(entry, 3, [1, 2, 3]));
      }

      final file = File(p.join(tmp.path, name))
        ..writeAsBytesSync(ZipEncoder().encode(zip));
      return file;
    }

    test('__MACOSX is not handed over as a mod folder', () async {
      final result = await ArchiveService.extractArchive(
        archiveFile: archive('mod.zip', [
          '__MACOSX/._mod.ini',
          'Yamato/mod.ini',
        ]),
        destinationDir: Directory(p.join(tmp.path, 'out'))
          ..createSync(recursive: true),
      );

      // Importing it would create a folder the library hides - and the store
      // title would go to it instead of the mod.
      expect(namesOf(result.extractedFolders!), ['Yamato']);
    });

    test('folders come back in a stable order', () async {
      final result = await ArchiveService.extractArchive(
        archiveFile: archive('mod.zip', [
          'Red/mod.ini',
          'Default/mod.ini',
          'Blue/mod.ini',
        ]),
        destinationDir: Directory(p.join(tmp.path, 'out'))
          ..createSync(recursive: true),
      );

      // Which one the install names after the store page must not depend on
      // the order the file system happens to list them in.
      expect(namesOf(result.extractedFolders!), ['Blue', 'Default', 'Red']);
    });

    test('loose files are still wrapped in a folder', () async {
      final result = await ArchiveService.extractArchive(
        archiveFile: archive('YamatoSkin.zip', ['mod.ini', 'body.dds']),
        destinationDir: Directory(p.join(tmp.path, 'out'))
          ..createSync(recursive: true),
      );

      expect(namesOf(result.extractedFolders!), ['YamatoSkin']);
    });
  });
}
