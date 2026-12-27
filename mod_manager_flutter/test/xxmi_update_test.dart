import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/services/marketplace_installer.dart';
import 'package:modlinq/services/marketplace_queue.dart';
import 'package:modlinq/services/xxmi_update.dart';
import 'package:modlinq/utils/mod_name.dart';

/// Updating an XXMI mod swaps its files under the same folder name. Whatever
/// goes wrong on the way, the mod the user has must stay exactly as it was.
void main() {
  late Directory tmp;
  late String library;
  late String backup;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('xxmi_update_');
    library = (Directory(p.join(tmp.path, 'library'))..createSync()).path;
    backup = p.join(tmp.path, 'backup');
  });

  tearDown(() {
    final _ = Process.runSync('chmod', ['-R', 'u+rwx', tmp.path]);
    tmp.deleteSync(recursive: true);
  });

  void mod(String name, Map<String, String> files) {
    for (final MapEntry(key: path, value: content) in files.entries) {
      File(p.join(library, name, path))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
    }
  }

  File zip(Map<String, String> files) {
    final archive = Archive();
    for (final MapEntry(key: path, value: content) in files.entries) {
      archive.add(ArchiveFile.string(path, content));
    }
    return File(p.join(tmp.path, 'download.zip'))
      ..writeAsBytesSync(ZipEncoder().encodeBytes(archive));
  }

  /// Every file below [dir] with its content, and every folder.
  Map<String, String> snapshot(String dir) => {
    for (final entity in Directory(
      dir,
    ).listSync(recursive: true, followLinks: false))
      p.relative(entity.path, from: dir): entity is File
          ? latin1.decode(entity.readAsBytesSync())
          : '<folder>',
  };

  String read(String name, String path) =>
      File(p.join(library, name, path)).readAsStringSync();

  Future<String> update(
    String name,
    File archive, {
    MarketplaceCancel? cancel,
  }) => XxmiUpdate.run(
    library: library,
    name: name,
    archive: archive,
    backupDir: backup,
    cancel: cancel,
  );

  /// Runs an update that must fail and checks that nothing in the library
  /// changed, hidden folders included.
  Future<void> expectRefused(
    String name,
    File archive,
    Object message, {
    MarketplaceCancel? cancel,
  }) async {
    final before = snapshot(library);
    await expectLater(
      update(name, archive, cancel: cancel),
      throwsA(isA<StateError>().having((e) => e.message, 'message', message)),
    );
    expect(snapshot(library), before);
    expect(Directory(backup).existsSync(), isFalse);
  }

  group('a good update', () {
    test(
      'swaps the files, keeps the settings, the link and the cover',
      () async {
        mod('Kay', {
          'Kay.ini':
              '[Constants]\nglobal persist \$hat = 2\n[KeyHat]\nkey = F6\n',
          'Textures/old.dds': 'old',
          'Preview.png': 'cover',
        });
        final link = Link(p.join(tmp.path, 'Mods', 'Kay'))
          ..createSync(p.join(library, 'Kay'), recursive: true);

        final kept = await update(
          'Kay',
          zip({
            'Kay v2/Kay.ini':
                '[Constants]\nglobal persist \$hat = 0\n'
                '[KeyHat]\nkey = H\n[KeyCoat]\nkey = C\n',
            'Kay v2/Textures/new.dds': 'new',
          }),
        );

        expect(
          read('Kay', 'Kay.ini'),
          '[Constants]\nglobal persist \$hat = 2\n'
          '[KeyHat]\nkey = F6\n[KeyCoat]\nkey = C\n',
        );
        expect(read('Kay', 'Textures/new.dds'), 'new');
        expect(read('Kay', 'Preview.png'), 'cover');
        expect(
          File(p.join(library, 'Kay', 'Textures', 'old.dds')).existsSync(),
          isFalse,
        );
        expect(
          File(p.join(link.path, 'Textures', 'new.dds')).readAsStringSync(),
          'new',
        );
        expect(Directory(library).listSync().map((e) => p.basename(e.path)), [
          'Kay',
        ]);

        expect(kept, p.join(backup, 'Kay'));
        expect(
          File(p.join(kept, 'Kay.ini')).readAsStringSync(),
          contains('key = F6'),
        );
        expect(
          File(p.join(kept, 'Textures', 'old.dds')).readAsStringSync(),
          'old',
        );
      },
    );

    test('a cover the new files bring wins', () async {
      mod('Kay', {'Kay.ini': '', 'preview.png': 'old cover'});

      final _ = await update(
        'Kay',
        zip({'Kay.ini': '', 'Preview.png': 'new cover'}),
      );

      expect(read('Kay', 'Preview.png'), 'new cover');
      expect(File(p.join(library, 'Kay', 'preview.png')).existsSync(), isFalse);
    });

    test('bytes outside ascii and Windows line ends survive', () async {
      final name = [
        0xEF,
        0xBB,
        0xBF,
        ...latin1.encode('; '),
        0xD6,
        0xD0,
        0x0D,
        0x0A,
      ];
      mod('Kay', {'Kay.ini': '[KeyHat]\r\nkey = F6\r\n'});
      final archive = Archive()
        ..add(
          ArchiveFile.bytes('Kay.ini', [
            ...name,
            ...ascii.encode('[KeyHat]\r\nkey = H\r\n'),
          ]),
        );
      final file = File(p.join(tmp.path, 'gbk.zip'))
        ..writeAsBytesSync(ZipEncoder().encodeBytes(archive));

      final _ = await update('Kay', file);

      expect(File(p.join(library, 'Kay', 'Kay.ini')).readAsBytesSync(), [
        ...name,
        ...ascii.encode('[KeyHat]\r\nkey = F6\r\n'),
      ]);
    });

    test('settings follow an ini that moved or was renamed', () async {
      mod('Moved', {
        'body.ini': '[KeyHat]\nkey = F6\n',
        'hair.ini': '[KeyHair]\nkey = F7\n',
      });
      mod('Renamed', {
        'v1.ini': '[KeyHat]\nkey = F6\n',
        'DISABLED v0.ini': '[KeyHat]\nkey = F9\n',
      });

      final _ = await update(
        'Moved',
        zip({
          'New/Body/body.ini': '[KeyHat]\nkey = H\n',
          'New/Hair/hair.ini': '[KeyHair]\nkey = J\n',
        }),
      );
      final _ = await update(
        'Renamed',
        zip({'New/v2.ini': '[KeyHat]\nkey = H\n'}),
      );

      expect(read('Moved', 'Body/body.ini'), contains('F6'));
      expect(read('Moved', 'Hair/hair.ini'), contains('F7'));
      expect(read('Renamed', 'v2.ini'), contains('F6'));
    });

    test('the second backup of a day does not replace the first', () async {
      mod('Kay', {'Kay.ini': 'one'});

      final first = await update('Kay', zip({'Kay.ini': 'two'}));
      final second = await update('Kay', zip({'Kay.ini': 'three'}));

      expect(first, isNot(second));
      expect(File(p.join(first, 'Kay.ini')).readAsStringSync(), 'one');
      expect(File(p.join(second, 'Kay.ini')).readAsStringSync(), 'two');
      expect(read('Kay', 'Kay.ini'), 'three');
    });

    test('what a crashed update left is swept, a young one is not', () async {
      mod('Kay', {'Kay.ini': 'one'});
      final now = DateTime.now().microsecondsSinceEpoch;
      final day = const Duration(days: 1).inMicroseconds;
      final stale = Directory(p.join(library, '.modlinq-update-${now - day}'))
        ..createSync();
      final young = Directory(p.join(library, '.modlinq-update-$now'))
        ..createSync();
      final old = Directory(p.join(library, '.modlinq-replaced-${now - day}'))
        ..createSync();

      final _ = await update('Kay', zip({'Kay.ini': 'two'}));

      expect(stale.existsSync(), isFalse);
      expect(young.existsSync(), isTrue);
      expect(old.existsSync(), isTrue, reason: 'may hold files of the user');
    });
  });

  group('a download with several mods', () {
    test('leaves the folders that are mods of their own alone', () async {
      mod('Kay', {'mod.ini': 'blue 1'});
      mod('Kay - Red', {'mod.ini': 'red 1'});

      final _ = await update(
        'Kay',
        zip({'Blue/mod.ini': 'blue 2', 'Red/mod.ini': 'red 2'}),
      );

      expect(read('Kay', 'mod.ini'), 'blue 2');
      expect(read('Kay - Red', 'mod.ini'), 'red 1');
    });

    test('is refused when the folder left over shares nothing', () async {
      mod('Kay', {'body.ini': '1'});
      mod('Kay - Red', {'mod.ini': 'red 1'});

      await expectRefused(
        'Kay',
        zip({'Green/arms.ini': '2', 'Red/mod.ini': 'red 2'}),
        contains('several mods'),
      );
    });

    test('finds its folder when the name leaves no room for more', () async {
      final name = 'K' * ModName.maxLength;
      mod(name, {'body.ini': '1'});

      final _ = await update(
        name,
        zip({'Arms/arms.ini': '2', 'Body/body.ini': '2'}),
      );

      expect(read(name, 'body.ini'), '2');
    });

    test('takes the folder with the same files', () async {
      mod('Kay', {'body.ini': '1', 'body.dds': 'b'});

      final _ = await update(
        'Kay',
        zip({
          'Body/body.ini': '2',
          'Body/body.dds': 'b2',
          'Arms/arms.ini': '2',
          'Notes/readme.txt': 'no ini here',
        }),
      );

      expect(read('Kay', 'body.dds'), 'b2');
      expect(File(p.join(library, 'Kay', 'arms.ini')).existsSync(), isFalse);
    });

    test('tells variants apart by the files that did not change', () async {
      mod('Kay', {'mod.ini': '1', 'body.dds': 'red'});

      final _ = await update(
        'Kay',
        zip({
          'Blue/mod.ini': '2',
          'Blue/body.dds': 'blu',
          'Red/mod.ini': '2',
          'Red/body.dds': 'red',
        }),
      );

      expect(read('Kay', 'body.dds'), 'red');
      expect(read('Kay', 'mod.ini'), '2');
    });

    test('is refused when no folder is clearly the mod', () async {
      mod('Kay', {'mod.ini': '1', 'body.dds': 'old'});

      await expectRefused(
        'Kay',
        zip({
          'Blue/mod.ini': '2',
          'Blue/body.dds': 'blu',
          'Red/mod.ini': '2',
          'Red/body.dds': 'red',
        }),
        allOf(contains('Blue'), contains('Red'), contains('Kay')),
      );
    });

    test('is refused when the signs disagree', () async {
      mod('Kay', {'mod.ini': '1', 'a.dds': 'a', 'b.dds': 'b', 'c.dds': 'c'});

      // More of the same names in one, more of the same content in the other.
      await expectRefused(
        'Kay',
        zip({
          'One/mod.ini': '2',
          'One/a.dds': 'x',
          'One/b.dds': 'x',
          'One/c.dds': 'x',
          'Two/mod.ini': '2',
          'Two/a.dds': 'a',
        }),
        contains('several mods'),
      );
    });
  });

  group('a failed update leaves the mod as it was', () {
    setUp(() {
      mod('Kay', {'Kay.ini': '[KeyHat]\nkey = F6\n', 'Textures/a.dds': 'old'});
    });

    test('broken archive', () async {
      final broken = File(p.join(tmp.path, 'broken.zip'))
        ..writeAsBytesSync([1, 2, 3]);

      await expectRefused('Kay', broken, isNotEmpty);
    });

    test('missing download', () async {
      await expectRefused(
        'Kay',
        File(p.join(tmp.path, 'gone.zip')),
        isNotEmpty,
      );
    });

    test('no ini in the new files', () async {
      await expectRefused('Kay', zip({'Kay/a.dds': 'new'}), contains('no ini'));
      await expectRefused(
        'Kay',
        zip({'Kay/DISABLED.ini': ''}),
        contains('no ini'),
      );
    });

    test('cancelled', () async {
      await expectRefused(
        'Kay',
        zip({'Kay.ini': 'new'}),
        contains('cancelled'),
        cancel: MarketplaceCancel()..cancel(),
      );
    });

    test('files of the mod that cannot be moved', () async {
      final locked = p.join(library, 'Kay');
      expect(Process.runSync('chmod', ['555', locked]).exitCode, 0);

      await expectRefused('Kay', zip({'Kay.ini': 'new'}), contains('Kay'));
    }, skip: Platform.isWindows);

    test('one folder of the mod that cannot be moved', () async {
      for (var i = 0; i < 20; i++) {
        mod('Kay', {'$i.txt': '$i'});
      }
      // Moving a folder to another parent needs the right to write to it.
      final locked = p.join(library, 'Kay', 'Textures');
      expect(Process.runSync('chmod', ['555', locked]).exitCode, 0);

      await expectRefused('Kay', zip({'Kay.ini': 'new'}), contains('Kay'));
    }, skip: Platform.isWindows);

    test('one folder of the new files that cannot be moved', () async {
      for (var i = 0; i < 20; i++) {
        mod('Fresh', {'$i.txt': 'new $i'});
        mod('Kay', {'$i.txt': 'old $i'});
      }
      mod('Fresh', {'Textures/a.dds': 'new'});
      final locked = p.join(library, 'Fresh', 'Textures');
      expect(Process.runSync('chmod', ['555', locked]).exitCode, 0);
      final before = snapshot(library);

      await expectLater(
        MarketplaceInstaller.replaceXxmiFolder(library, 'Kay', 'Fresh', backup),
        throwsStateError,
      );

      expect(snapshot(library), before);
      expect(Directory(backup).existsSync(), isFalse);
    }, skip: Platform.isWindows);

    test('a library that cannot be written', () async {
      final archive = zip({'Kay.ini': 'new'});
      final before = snapshot(library);
      expect(Process.runSync('chmod', ['555', library]).exitCode, 0);

      await expectLater(
        update('Kay', archive),
        throwsA(isA<FileSystemException>()),
      );

      expect(snapshot(library), before);
    }, skip: Platform.isWindows);

    test('a mod that is gone', () async {
      await expectRefused('Ellen', zip({'Kay.ini': 'new'}), contains('Ellen'));
    });
  });

  test(
    'a finished update is sealed, a backup that fails is not a failure',
    () async {
      mod('Kay', {'Kay.ini': 'old'});
      // A file where the backup folder should go.
      File(backup).writeAsStringSync('in the way');
      final cancel = MarketplaceCancel();

      final kept = await update('Kay', zip({'Kay.ini': 'new'}), cancel: cancel);

      expect(cancel.isSealed, isTrue);
      expect(read('Kay', 'Kay.ini'), 'new');
      expect(p.isWithin(library, kept), isTrue);
      expect(File(p.join(kept, 'Kay.ini')).readAsStringSync(), 'old');
    },
  );

  test('a name that is not one folder is refused', () async {
    for (final name in ['', '..', 'a/b']) {
      await expectLater(
        update(name, zip({'Kay.ini': ''})),
        throwsArgumentError,
      );
    }
  });
}
