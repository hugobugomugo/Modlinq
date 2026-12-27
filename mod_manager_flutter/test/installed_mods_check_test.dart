import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/integrity/installed_mods_check.dart';
import 'package:modlinq/integrity/integrity_finding.dart';
import 'package:modlinq/integrity/mod_check_input.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:path/path.dart' as p;

/// Scope B of "Check files": what the game folder holds of every library mod.
void main() {
  late Directory tmp;
  late String library;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('installed_mods_');
    library = p.join(tmp.path, 'library');
    Directory(library).createSync();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void write(String path, [String content = 'x']) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  /// A library mod whose files hold their own path.
  void libraryMod(String name, List<String> files) {
    for (final file in files) {
      write(p.join(library, name, file), file);
    }
  }

  Future<List<IntegrityFinding>> check(
    ModCheckInput input, {
    bool deep = true,
  }) => Isolate.run(() => checkInstalledMods(input, deep: deep));

  Future<List<String>> texts(ModCheckInput input, {bool deep = true}) async => [
    for (final finding in await check(input, deep: deep)) finding.text,
  ];

  group('linked mods', () {
    late String mods;

    setUp(() {
      mods = p.join(tmp.path, 'XXMI', 'Mods');
      Directory(mods).createSync(recursive: true);
      libraryMod('A', ['mod.ini']);
    });

    ModCheckInput input({Set<String> enabled = const {'A'}, String? root}) =>
        ModCheckInput(
          game: GameType.endfield,
          libraryRoot: '${root ?? library}${p.separator}',
          gameTarget: '$mods${p.separator}',
          enabled: enabled,
        );

    void link(String name, String target) =>
        Link(p.join(mods, name)).createSync(target);

    test('a mod that is linked and on is fine', () async {
      link('A', p.join(library, 'A'));
      expect(await check(input()), isEmpty);
    });

    test('a link through another path to the same folder is fine', () async {
      Link(p.join(tmp.path, 'alias')).createSync(library);
      link('A', p.join(tmp.path, 'alias', 'A'));
      expect(await check(input()), isEmpty);
    });

    test('no link', () async {
      expect(await texts(input()), ['A: link in the game folder is missing']);
      expect(await check(input(enabled: {})), isEmpty);
    });

    test('a link that is not recorded as on', () async {
      link('A', p.join(library, 'A'));
      final found = await check(input(enabled: {}));
      expect(found.single.kind, FindingKind.linkedNotRecorded);
      expect(found.single.gameKey, 'endfield');
      expect(found.single.subject, 'A');
    });

    test('links to nowhere and to somewhere else', () async {
      libraryMod('B', ['mod.ini']);
      final gone = p.join(tmp.path, 'gone');
      final other = p.join(tmp.path, 'other');
      Directory(other).createSync();
      link('A', gone);
      link('B', other);

      expect(await texts(input(enabled: {'A', 'B'})), [
        'A: link points to $gone, which is gone',
        'B: link points to $other instead of the library',
      ]);
    });

    test('a real folder where the link belongs', () async {
      Directory(p.join(mods, 'A')).createSync();
      expect(
        (await check(input(enabled: {}))).single.kind,
        FindingKind.notALink,
      );
    });

    test('two games sharing one Mods folder see only their own mods', () async {
      final other = p.join(tmp.path, 'other_library');
      Directory(p.join(other, 'W')).createSync(recursive: true);
      link('A', p.join(library, 'A'));
      link('W', p.join(other, 'W'));

      expect(await check(input()), isEmpty);
      expect(await check(input(enabled: {'W'}, root: other)), isEmpty);
    });

    test('a missing Mods folder is one finding', () async {
      libraryMod('B', ['mod.ini']);
      Directory(mods).deleteSync();

      final found = await check(input(enabled: {'A', 'B'}));
      expect(found.single.kind, FindingKind.modsFolderMissing);
      expect(found.single.detail, mods);
      expect(await check(input(enabled: {'Gone'})), isEmpty);
    });

    test('a missing game is never rebuilt', () async {
      Directory(p.dirname(mods)).deleteSync(recursive: true);

      final found = await check(input());
      expect(found.single.kind, FindingKind.gameFolderMissing);
      expect(found.single.detail, p.dirname(mods));
      expect(actionsFor(found.single, appRepairable: true), isEmpty);
    });

    test('a missing library is not reported per mod', () async {
      Directory(library).deleteSync(recursive: true);
      expect(await check(input()), isEmpty);
    });
  });

  group('pak mods', () {
    late String game;
    late String paks;
    late String binaries;

    setUp(() {
      game = p.join(tmp.path, 'game');
      paks = p.join(game, 'Paks', '~mods');
      binaries = p.join(game, 'Win64');
      Directory(paks).createSync(recursive: true);
      Directory(binaries).createSync(recursive: true);
    });

    ModCheckInput input({
      Set<String> enabled = const {'Skin'},
      Map<String, String> categories = const {},
      GameType type = GameType.nte,
    }) => ModCheckInput(
      game: type,
      libraryRoot: library,
      gameTarget: paks,
      gameRoot: game,
      asiTarget: binaries,
      enabled: enabled,
      categories: categories,
    );

    /// Copies library mod [name] to [folder] below `~mods`.
    void install(String name, String folder, {Set<String> without = const {}}) {
      final root = Directory(p.join(library, name));
      for (final file in root.listSync(recursive: true).whereType<File>()) {
        final relative = p.relative(file.path, from: root.path);
        if (without.contains(relative)) continue;
        write(p.join(paks, folder, relative), file.readAsStringSync());
      }
    }

    test('a full copy is fine, also below a category', () async {
      libraryMod('Skin', ['a.pak', 'sub/a.ucas', 'preview.png']);
      install('Skin', 'Skin', without: {'preview.png'});
      expect(await check(input()), isEmpty);

      Directory(p.join(paks, 'Zero')).createSync();
      final _ = Directory(
        p.join(paks, 'Skin'),
      ).renameSync(p.join(paks, 'Zero', 'Skin'));
      expect(await check(input(categories: {'Skin': 'Zero'})), isEmpty);
      expect(await check(input()), isEmpty);
    });

    test('missing files', () async {
      libraryMod('Skin', ['a.pak', 'a.ucas', 'a.utoc']);
      expect(await texts(input()), [
        'Skin: 3 of its files are missing from the game folder',
      ]);
      install('Skin', 'Skin', without: {'a.ucas'});
      expect(await texts(input()), [
        'Skin: 1 of its files is missing from the game folder',
      ]);
    });

    test('a changed and a missing file are one finding that asks', () async {
      libraryMod('Skin', ['a.pak', 'a.ucas', 'a.utoc']);
      install('Skin', 'Skin', without: {'a.ucas'});
      write(p.join(paks, 'Skin', 'a.utoc'), 'edited by hand');

      final found = await check(input());
      expect(found.single.kind, FindingKind.gameFilesDiffer);
      expect(found.single.count, 2);
      expect(found.single.detail, 'a.utoc');
      final actions = actionsFor(found.single, appRepairable: true);
      expect(actions.single.asks, isTrue);
    });

    test('same size with other content shows only in a deep check', () async {
      libraryMod('Skin', ['a.pak']);
      write(p.join(paks, 'Skin', 'a.pak'), 'b.pak');

      expect((await check(input())).single.kind, FindingKind.gameFilesDiffer);
      expect(await check(input(), deep: false), isEmpty);
    });

    test('copies of a mod that is off', () async {
      libraryMod('Skin', ['a.pak', 'a.ucas']);
      install('Skin', 'Skin');
      expect(
        (await check(input(enabled: {}))).single.kind,
        FindingKind.copiedNotRecorded,
      );

      File(p.join(paks, 'Skin', 'a.ucas')).deleteSync();
      write(p.join(paks, 'Skin', 'mine.txt'));
      expect(await texts(input(enabled: {})), [
        'Skin: 1 file of a partial copy is left in the game folder',
      ]);
    });

    test('a broken copy next to a complete one', () async {
      libraryMod('Skin', ['pack/a.pak', 'pack/all/order.txt', 'pack/mod.json']);
      install('Skin', 'Zero/Skin', without: {p.join('pack', 'mod.json')});
      for (final file in ['a.pak', r'all\order.txt', 'mod.json']) {
        write(p.join(paks, 'Skin', 'pack\\$file'));
      }

      expect(await texts(input(categories: {'Skin': 'Zero'})), [
        'Skin: 3 files of a second copy are left in ~mods/Skin',
      ]);
    }, testOn: '!windows');

    test('broken names inside the folder the game reads', () async {
      libraryMod('Skin', ['pack/a.pak']);
      write(p.join(paks, 'Skin', r'pack\a.pak'));
      expect(await texts(input()), [
        'Skin: 1 of its files is missing from the game folder',
        'Skin: 1 file of a second copy is left in ~mods/Skin',
      ]);

      install('Skin', 'Skin');
      expect((await check(input())).single.kind, FindingKind.secondCopy);
    }, testOn: '!windows');

    test('one folder reached by two names is one copy', () async {
      libraryMod('Skin', ['a.pak']);
      install('Skin', 'Zero/Skin');
      Link(p.join(paks, 'Alias')).createSync(p.join(paks, 'Zero'));
      expect(await check(input(categories: {'Skin': 'Zero'})), isEmpty);
    });

    test("another mod's subfolder is no second copy", () async {
      libraryMod('Skin', ['a.pak']);
      libraryMod('Bundle', ['b.pak', 'Skin/a.pak']);
      install('Skin', 'Skin');
      install('Bundle', 'Bundle');
      expect(await check(input(enabled: {'Skin', 'Bundle'})), isEmpty);
    });

    test('files next to the game binary belong to everyone', () async {
      // A real plugin mod brings the loader's own dll under the same name.
      libraryMod('Plugin', ['x.asi', 'version.dll', 'Readme.txt']);
      write(p.join(binaries, 'version.dll'), 'the loader has its own');
      expect(await check(input(enabled: {})), isEmpty);

      write(p.join(binaries, 'x.asi'), 'x.asi');
      write(p.join(binaries, 'Readme.txt'), 'of something else');
      expect(await check(input(enabled: {'Plugin'})), isEmpty);

      write(p.join(binaries, 'x.asi'), 'another version');
      final found = await check(input(enabled: {'Plugin'}));
      expect(found.single.kind, FindingKind.gameFilesDiffer);
      expect(found.single.detail, 'x.asi');
    });

    test('a folder that cannot be read does not end the check', () async {
      libraryMod('Skin', ['a.pak']);
      libraryMod('Tail', ['b.pak']);
      install('Skin', 'Skin');
      final locked = p.join(paks, 'Skin');
      final _ = Process.runSync('chmod', ['000', locked]);
      addTearDown(() => Process.runSync('chmod', ['755', locked]));

      expect(await texts(input(enabled: {'Skin', 'Tail'})), [
        'Skin: not checked, cannot read $locked',
        'Tail: 1 of its files is missing from the game folder',
      ]);
    }, testOn: 'linux');

    test('a mod Silver Palace refuses is left alone', () async {
      libraryMod('Skin', ['a.pak', 'winmm.dll']);
      expect(await check(input(type: GameType.silverPalace)), isEmpty);
    });

    test('a missing game is never rebuilt', () async {
      libraryMod('Skin', ['a.pak']);
      Directory(game).deleteSync(recursive: true);
      expect((await check(input())).single.kind, FindingKind.gameFolderMissing);
    });
  });

  group('Deadlock', () {
    late String game;
    late String addons;

    setUp(() {
      game = p.join(tmp.path, 'Deadlock');
      addons = p.join(game, 'game', 'citadel', 'addons');
      Directory(addons).createSync(recursive: true);
    });

    ModCheckInput input(Map<String, int> slots) => ModCheckInput(
      game: GameType.deadlock,
      libraryRoot: library,
      gameTarget: addons,
      gameRoot: game,
      enabled: slots.keys.toSet(),
      slots: slots,
    );

    test('slots with everything in place are fine', () async {
      libraryMod('A', ['skin_dir.vpk', 'skin_000.vpk', 'notes.txt']);
      libraryMod('B', ['plain.vpk']);
      write(p.join(addons, 'pak03_dir.vpk'), 'skin_dir.vpk');
      write(p.join(addons, 'pak03_000.vpk'), 'skin_000.vpk');
      write(p.join(addons, 'pak12_dir.vpk'), 'plain.vpk');
      write(p.join(addons, 'readme.txt'));
      expect(await check(input({'A': 3, 'B': 12})), isEmpty);
    });

    test('missing and changed archives', () async {
      libraryMod('A', ['skin_dir.vpk']);
      libraryMod('B', ['plain.vpk']);
      write(p.join(addons, 'pak12_dir.vpk'), 'other.vpk');

      final found = await check(input({'A': 3, 'B': 12}));
      expect(found.map((f) => (f.subject, f.kind)), [
        ('A', FindingKind.gameFilesMissing),
        ('B', FindingKind.gameFilesDiffer),
      ]);
      expect(found.last.detail, 'pak12_dir.vpk');
    });

    test('archives and slots without a mod', () async {
      write(p.join(addons, 'pak07_dir.vpk'));
      write(p.join(addons, 'modlinq-swap_dir.vpk'));
      expect(await texts(input({'Gone': 5})), [
        'Gone: holds load-order slot 5 but is not in the library',
        'modlinq-swap_dir.vpk in addons belongs to no Modlinq mod',
        'pak07_dir.vpk in addons belongs to no Modlinq mod',
      ]);
    });
  });

  test('an input without the folders its game needs is refused', () {
    expect(
      () => ModCheckInput(
        game: GameType.nte,
        libraryRoot: library,
        gameTarget: '/game/~mods',
      ),
      throwsArgumentError,
    );
    expect(
      () => ModCheckInput(
        game: GameType.zzz,
        libraryRoot: ' ',
        gameTarget: '/game/Mods',
      ),
      throwsArgumentError,
    );
  });
}
