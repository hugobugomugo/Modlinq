import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/services/broken_mods.dart';

/// Archives with a root ini next to subfolders used to import as folders
/// without their ini, one per subfolder. These find exactly those.
void main() {
  late Directory library;

  setUp(() => library = Directory.systemTemp.createTempSync('broken_mods_'));
  tearDown(() => library.deleteSync(recursive: true));

  void mod(String name, List<String> files) {
    for (final file in files) {
      File(p.join(library.path, name, file))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
    }
  }

  test(
    'a marketplace mod without ini is broken, with its split parts',
    () async {
      mod('Kay Summer Waffle', ['Textures/body.dds', 'res/face.ib']);
      mod('Kay Summer Waffle - Buffers', ['Body.buf']);
      mod('Kay Summer Waffle - Meshes', ['Body.vb']);
      mod('Kay Summer Waffle - Blue', ['Blue.ini']);
      mod('Kay Summer Waffles - Extra', ['a.buf']);
      mod('Healthy', ['deep/er/Mod.ini', 'Textures/a.dds']);
      mod('Healthy - Textures', ['a.dds']);
      mod('Hand Dropped', ['Textures/a.dds']);
      mod('Hand Dropped - Textures', ['a.dds']);

      final scan = await BrokenMods.scan(library.path, {
        '754351': 'Kay Summer Waffle',
        '1': 'Healthy',
        '719941': null,
        '5': 'Gone',
      });

      expect(scan.mods, hasLength(1));
      expect(scan.mods.single.name, 'Kay Summer Waffle');
      expect(scan.mods.single.modId, 754351);
      expect(scan.mods.single.parts, [
        'Kay Summer Waffle - Buffers',
        'Kay Summer Waffle - Meshes',
      ]);
      expect(scan.partCount, 2);
      expect(scan.unnamed, 1);
    },
  );

  test('a part goes to the longest broken base it starts with', () async {
    mod('Foo', ['a.dds']);
    mod('Foo - Bar', ['b.dds']);
    mod('Foo - Bar - Textures', ['c.dds']);

    final scan = await BrokenMods.scan(library.path, {
      '1': 'Foo',
      '2': 'Foo - Bar',
    });

    final parts = {for (final m in scan.mods) m.name: m.parts};
    expect(parts, {
      'Foo': <String>[],
      'Foo - Bar': ['Foo - Bar - Textures'],
    });
  });

  test('a name cut at the length limit still finds its parts', () async {
    final long = 'L' * 80;
    mod(long, ['a.dds']);
    mod('$long (2)', ['b.buf']);
    mod('L' * 79, ['c.buf']);

    final scan = await BrokenMods.scan(library.path, {'1': long});

    expect(scan.mods.single.parts, ['$long (2)']);
  });

  test('a walk that hits the cap counts as healthy', () async {
    mod('Big', [for (var i = 0; i < 10; i++) 'Textures/$i.dds']);
    mod('Big - Buffers', ['a.buf']);

    final capped = await BrokenMods.scan(library.path, {
      '1': 'Big',
    }, walkCap: 5);
    expect(capped.mods, isEmpty);

    final full = await BrokenMods.scan(library.path, {'1': 'Big'}, walkCap: 50);
    expect(full.mods.single.parts, ['Big - Buffers']);
  });

  test('a missing library finds nothing', () async {
    final scan = await BrokenMods.scan(p.join(library.path, 'nope'), {
      '1': 'A',
    });

    expect(scan.mods, isEmpty);
    expect(scan.unnamed, 0);
  });

  test('backup folder is dated and per game', () {
    final dir = BrokenMods.backupDir('/data', 'endfield', DateTime(2026, 3, 4));

    expect(dir, p.join('/data', 'backup', 'broken-2026-03-04', 'endfield'));
  });

  group('moveToBackup', () {
    late Directory backup;

    setUp(() => backup = Directory(p.join(library.path, '.backup')));

    test('moves the folder and keeps an existing backup', () async {
      mod('Part', ['a.buf']);
      mod('.backup/Part', ['old.buf']);

      final moved = await BrokenMods.moveToBackup(
        p.join(library.path, 'Part'),
        backup.path,
      );

      expect(Directory(p.join(library.path, 'Part')).existsSync(), isFalse);
      expect(p.basename(moved), 'Part (2)');
      expect(File(p.join(moved, 'a.buf')).readAsStringSync(), 'x');
      expect(File(p.join(backup.path, 'Part', 'old.buf')).existsSync(), isTrue);
    });

    test('copy across file systems keeps every file', () async {
      mod('Part', ['a.buf', 'sub/b.dds']);
      final target = p.join(backup.path, 'Copy');

      await BrokenMods.copyVerified(p.join(library.path, 'Part'), target);

      expect(File(p.join(target, 'a.buf')).readAsStringSync(), 'x');
      expect(File(p.join(target, 'sub', 'b.dds')).readAsStringSync(), 'x');
      expect(Directory(p.join(library.path, 'Part')).existsSync(), isTrue);
    });
  });
}
