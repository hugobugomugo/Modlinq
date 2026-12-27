import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/integrity/file_scan.dart';
import 'package:modlinq/integrity/library_hashes.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/packs/pack_contents.dart';
import 'package:modlinq/packs/pack_manifest.dart';
import 'package:path/path.dart' as p;

/// The per-game record of what every library mod's files looked like when
/// Modlinq last touched them.
void main() {
  late Directory tmp;
  late String library;
  late LibraryHashStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('library_hashes_');
    library = p.join(tmp.path, 'library');
    store = LibraryHashStore(p.join(tmp.path, 'hashes'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String mod(String name, Map<String, String> files, {String? root}) {
    for (final MapEntry(key: path, value: content) in files.entries) {
      File(p.join(root ?? library, name, path))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
    }
    return p.join(root ?? library, name);
  }

  LibraryRecords records([String key = 'nte']) =>
      LibraryRecords.readSync(store.fileOf(key), key);

  Map<String, String> sums(String name, [String key = 'nte']) => {
    for (final file in records(key).mods[name]!.files) file.path: file.sha256,
  };

  String sumOf(String content) => '${sha256.convert(content.codeUnits)}';

  test('every game has a layout and a record file of its own', () {
    for (final key in packKeys) {
      final layout = modLayoutOf(GameTypeX.fromKey(key));
      expect(
        layout == ModLayout.links,
        !GameTypeX.fromKey(key).usesPakMods,
        reason: key,
      );
      expect(p.basename(store.fileOf(key)), '$key.json');
    }
    expect(() => store.fileOf('../nte'), throwsArgumentError);
  });

  group('file format', () {
    final sha = 'a' * 64;

    test('records survive encode and decode', () {
      final back = LibraryRecords.decode(
        LibraryRecords(
          key: 'nte',
          root: '/mods/nte',
          mods: {
            'Skin': ModRecord(
              files: [PackFile(path: 'sub/a.pak', bytes: 3, sha256: sha)],
              archive: 'skin_v2.zip',
            ),
            'Local': const ModRecord(files: []),
          },
        ).encode(),
        'nte',
      );

      expect(back.root, '/mods/nte');
      expect(back.mods.keys, ['Skin', 'Local']);
      expect(back.mods['Skin']!.files.single.path, 'sub/a.pak');
      expect(back.mods['Skin']!.archive, 'skin_v2.zip');
      expect(back.mods['Local']!.archive, isNull);
    });

    test('anything malformed is refused', () {
      String json({
        String name = 'Skin',
        String path = 'a.pak',
        String? sum,
        String key = 'nte',
        int version = 1,
      }) =>
          '{"version":$version,"key":"$key","root":"/m","mods":{"$name":'
          '{"files":[{"path":"$path","bytes":1,"sha256":"${sum ?? sha}"}]}}}';

      expect(LibraryRecords.decode(json(), 'nte').mods, hasLength(1));
      final bad = {
        'name with a slash': json(name: 'a/b'),
        'name with a backslash': json(name: r'a\\b'),
        'name that climbs out': json(name: '..'),
        'path that climbs out': json(path: '../a.pak'),
        'bad sha': json(sum: 'xyz'),
        'another game': json(key: 'sp'),
        'another format': json(version: 2),
        'not json': 'nope',
      };
      for (final entry in bad.entries) {
        expect(
          () => LibraryRecords.decode(entry.value, 'nte'),
          throwsFormatException,
          reason: entry.key,
        );
      }
    });
  });

  group('store', () {
    test('records what counts as the mod', () async {
      final dir = mod('Skin', {'a.pak': 'one', 'preview.png': 'pic'});

      expect(await store.recordMod('nte', dir), isTrue);

      expect(sums('Skin'), {'a.pak': sumOf('one')});
      expect(records().root, library);
    });

    test('operations run in the order they were asked for', () async {
      final dir = mod('Fresh', {'a.pak': 'one'});

      unawaited(store.recordMod('nte', dir));
      unawaited(store.setArchive('nte', 'Fresh', 'x.zip'));
      unawaited(store.renameMod('nte', 'Fresh', 'Skin'));
      await store.idle('nte');

      expect(records().mods.keys, ['Skin']);
      expect(records().mods['Skin']!.archive, 'x.zip');
      expect(sums('Skin'), {'a.pak': sumOf('one')});
    });

    test('a rename without a record drops what the old name had', () async {
      final dir = mod('Skin', {'a.pak': 'one'});
      expect(await store.recordMod('nte', dir), isTrue);

      expect(await store.renameMod('nte', 'Unknown', 'Skin'), isTrue);

      expect(records().mods, isEmpty);
    });

    test('forget drops one mod, deleting the game drops the file', () async {
      expect(await store.recordMod('nte', mod('A', {'a.pak': 'a'})), isTrue);
      expect(await store.recordMod('nte', mod('B', {'b.pak': 'b'})), isTrue);

      expect(await store.forgetMod('nte', 'A'), isTrue);
      expect(records().mods.keys, ['B']);

      expect(await store.deleteGame('nte'), isTrue);
      expect(File(store.fileOf('nte')).existsSync(), isFalse);
    });

    test('a mod recorded in another library folder starts over', () async {
      final moved = p.join(tmp.path, 'moved');
      expect(await store.recordMod('nte', mod('A', {'a.pak': 'a'})), isTrue);
      expect(
        await store.recordMod(
          'nte',
          '${mod('B', {'b.pak': 'b'})}${p.separator}',
        ),
        isTrue,
      );
      expect(records().mods.keys, ['A', 'B']);

      expect(
        await store.recordMod('nte', mod('C', {'c.pak': 'c'}, root: moved)),
        isTrue,
      );

      expect(records().root, moved);
      expect(records().mods.keys, ['C']);
    });

    test(
      'a rewritten file gets its new sum, an unknown mod stays unknown',
      () async {
        final dir = mod('Skin', {'mod.ini': 'x = 1', 'b.ini': 'b'});
        final ini = File(p.join(dir, 'mod.ini'));
        expect(await store.rehashFile('zzz', dir, ini.path), isTrue);
        expect(File(store.fileOf('zzz')).existsSync(), isFalse);

        expect(await store.recordMod('zzz', dir), isTrue);
        ini.writeAsStringSync('x = 2222');
        expect(await store.rehashFile('zzz', dir, ini.path), isTrue);

        expect(sums('Skin', 'zzz'), {
          'mod.ini': sumOf('x = 2222'),
          'b.ini': sumOf('b'),
        });
      },
    );

    test('recording again keeps the archive name', () async {
      final dir = mod('Skin', {'a.pak': 'one'});
      expect(await store.recordMod('nte', dir), isTrue);
      expect(await store.setArchive('nte', 'Skin', 'x.zip'), isTrue);
      File(p.join(dir, 'b.pak')).writeAsStringSync('two');
      expect(await store.recordMod('nte', dir), isTrue);

      expect(records().mods['Skin']!.archive, 'x.zip');
      expect(sums('Skin').keys, ['a.pak', 'b.pak']);
    });

    test('a mod that is gone by its turn is not an error', () async {
      final dir = mod('Skin', {'a.pak': 'one'});
      expect(await store.recordMod('nte', dir), isTrue);
      Directory(dir).deleteSync(recursive: true);

      expect(await store.recordMod('nte', dir), isTrue);

      expect(records().mods, isEmpty);
    });

    test('unreadable records are left alone until a new baseline', () async {
      final dir = mod('Skin', {'a.pak': 'one'});
      File(store.fileOf('nte'))
        ..createSync(recursive: true)
        ..writeAsStringSync('garbage');

      expect(await store.recordMod('nte', dir), isFalse);
      expect(File(store.fileOf('nte')).readAsStringSync(), 'garbage');

      final baseline = {
        'Skin': ModRecord(
          files: [PackFile(path: 'a.pak', bytes: 3, sha256: sumOf('one'))],
        ),
      };
      expect(
        await store.mergeBaselines('nte', library, baseline, replaceAll: true),
        isTrue,
      );
      expect(sums('Skin'), {'a.pak': sumOf('one')});
    });

    test('a baseline adds to the records it finds', () async {
      expect(await store.recordMod('nte', mod('A', {'a.pak': 'a'})), isTrue);
      final _ = mod('B', {'b.pak': 'b'});
      // The check read "Gone" before it was deleted, and "A" before that was
      // recorded.
      const baseline = {
        'A': ModRecord(files: []),
        'B': ModRecord(files: []),
        'Gone': ModRecord(files: []),
      };

      expect(
        await store.mergeBaselines('nte', library, baseline, replaceAll: false),
        isTrue,
      );
      expect(records().mods.keys, unorderedEquals(['A', 'B']));
      expect(sums('A'), {'a.pak': sumOf('a')});

      expect(
        await store.mergeBaselines('nte', library, baseline, replaceAll: true),
        isTrue,
      );
      expect(sums('A'), isEmpty);
    });

    test('files are read only once no further change comes in', () async {
      store = LibraryHashStore(
        store.root,
        settle: const Duration(milliseconds: 400),
      );
      final dir = mod('Skin', {'a.pak': 'one'});

      final recorded = store.recordMod('nte', dir);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final moved = Directory(dir).renameSync(p.join(library, 'Coat'));
      expect(await store.recordMod('nte', moved.path), isTrue);

      expect(await recorded, isTrue);
      expect(records().mods.keys, ['Coat']);
    });

    test('an unknown game is refused without an error in the caller', () async {
      expect(await store.forgetMod('doom', 'A'), isFalse);
    });
  });
}
