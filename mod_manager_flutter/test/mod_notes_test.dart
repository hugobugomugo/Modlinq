import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/services/mod_notes.dart';

void main() {
  group('find', () {
    const dir = '/lib/mod';

    test('keeps txt and md files, any case, top-level first', () {
      final found = ModNotes.find(dir, [
        '$dir/a.pak',
        '$dir/sub/Notes.MD',
        '$dir/shortcut_key.txt',
        '$dir/README.TXT',
        '$dir/mod.ini',
      ]);

      expect(found, ['README.TXT', 'shortcut_key.txt', 'sub/Notes.MD']);
    });

    test('looks two folder levels deep and no further', () {
      final found = ModNotes.find(dir, [
        '$dir/one/two/deep.txt',
        '$dir/one/near.txt',
      ]);

      expect(found, ['one/near.txt']);
    });

    test('ignores files outside the mod folder', () {
      expect(ModNotes.find(dir, ['/lib/other/readme.txt']), isEmpty);
    });

    test('keeps at most ten', () {
      final found = ModNotes.find(dir, [
        for (var i = 0; i < 25; i++) '$dir/note$i.txt',
      ]);

      expect(found.length, ModNotes.maxFiles);
    });

    test('a mod with absurdly many files shows no notes instead of failing', () {
      final files = List<String>.filled(100001, '$dir/x.txt');

      expect(ModNotes.find(dir, files), isEmpty);
    });

    test('a mod without text files has none', () {
      expect(ModNotes.find(dir, ['$dir/x.pak', '$dir/x.ucas']), isEmpty);
    });
  });

  group('decode', () {
    test('reads plain utf-8, chinese included', () {
      expect(ModNotes.decode(utf8.encode('小键盘 1 切换')), '小键盘 1 切换');
    });

    test('drops a utf-8 byte order mark', () {
      expect(ModNotes.decode([0xEF, 0xBB, 0xBF, ...utf8.encode('F1 menu')]), 'F1 menu');
    });

    test('reads utf-16 little endian by its mark', () {
      expect(ModNotes.decode([0xFF, 0xFE, 0x4E, 0x00, 0x31, 0x00]), 'N1');
    });

    test('reads utf-16 big endian by its mark', () {
      expect(ModNotes.decode([0xFE, 0xFF, 0x00, 0x4E, 0x00, 0x31]), 'N1');
    });

    test('a few broken bytes still show the rest', () {
      final text = ModNotes.decode([...utf8.encode('Numpad 1 toggles the hat '), 0xE4]);

      expect(text, startsWith('Numpad 1 toggles the hat'));
    });

    test('a file in an unknown encoding is reported, not shown as garbage', () {
      // GBK for 小键盘切换, which is not utf-8.
      final gbk = [0xD0, 0xA1, 0xBC, 0xFC, 0xC5, 0xCC, 0xC7, 0xD0, 0xBB, 0xBB];

      expect(ModNotes.decode(gbk), isNull);
    });

    test('utf-16 cut inside a surrogate pair stays well formed', () {
      // U+1F600 is D83D DE00; only the high half made it in.
      final text = ModNotes.decode([
        0xFF, 0xFE,
        for (final unit in 'Numpad 1 hat'.codeUnits) ...[unit, 0x00],
        0x3D, 0xD8,
      ]);

      expect(text, 'Numpad 1 hat\uFFFD');
    });

    test('an empty file is empty text', () {
      expect(ModNotes.decode(const []), '');
    });
  });

  group('read', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('mod_notes_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('reads each file under its relative name', () async {
      File(p.join(dir.path, 'shortcut_key.txt')).writeAsStringSync('Numpad 1 sleeve');
      Directory(p.join(dir.path, 'sub')).createSync();
      File(p.join(dir.path, 'sub', 'readme.md')).writeAsStringSync('# Hat\nF2');

      final notes = await ModNotes.read(dir.path, ['shortcut_key.txt', 'sub/readme.md']);

      expect(notes.map((n) => n.name), ['shortcut_key.txt', 'sub/readme.md']);
      expect(notes.first.text, 'Numpad 1 sleeve');
      expect(notes.last.text, '# Hat\nF2');
      expect(notes.first.truncated, isFalse);
    });

    test('stops at 64 KB and says so', () async {
      File(p.join(dir.path, 'big.txt')).writeAsStringSync('a' * (ModNotes.maxBytes + 500));

      final note = (await ModNotes.read(dir.path, ['big.txt'])).single;

      expect(note.text!.length, ModNotes.maxBytes);
      expect(note.truncated, isTrue);
    });

    test('never reads outside the mod folder', () async {
      final name = '${p.basename(dir.path)}_secret.txt';
      final outside = File(p.join(dir.parent.path, name))..writeAsStringSync('secret');
      addTearDown(outside.deleteSync);

      expect(await ModNotes.read(dir.path, ['../$name']), isEmpty);
      expect(await ModNotes.read(dir.path, [outside.path]), isEmpty);
    });

    test('never follows a linked folder out of the mod', () async {
      final outside = Directory.systemTemp.createTempSync('mod_notes_outside_');
      addTearDown(() => outside.deleteSync(recursive: true));
      File(p.join(outside.path, 'x.txt')).writeAsStringSync('secret');
      Link(p.join(dir.path, 'docs')).createSync(outside.path);

      expect(await ModNotes.read(dir.path, ['docs/x.txt']), isEmpty);
    });

    test('a file gone since the listing is skipped', () async {
      expect(await ModNotes.read(dir.path, ['gone.txt']), isEmpty);
    });

    test('refuses more than ten names', () async {
      expect(
        () => ModNotes.read(dir.path, [for (var i = 0; i < 11; i++) 'n$i.txt']),
        throwsArgumentError,
      );
    });
  });
}
