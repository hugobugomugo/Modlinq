import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/models/character_info.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/nte_mod_installer.dart';
import 'package:modlinq/services/nte_mod_library.dart';
import 'package:modlinq/services/nte_mod_manager.dart';
import 'package:modlinq/services/nte_mods_adapter.dart';
import 'package:modlinq/utils/mod_categories.dart';
import 'package:modlinq/utils/mod_conflicts.dart';

/// Enabled mods that may overwrite each other, told from names and folders.
void main() {
  ModInfo mod(
    String name,
    String character, {
    bool on = true,
    Set<int> priorities = const {},
  }) => ModInfo(
    id: name,
    name: name,
    characterId: character,
    isActive: on,
    priorities: priorities,
  );

  List<(ModConflictReason, String, String)> found(
    List<ModInfo> mods, {
    bool multi = true,
  }) => [
    for (final conflict in findModConflicts(mods, multi: multi))
      (conflict.reason, conflict.key, conflict.names.join(' + ')),
  ];

  group('character', () {
    test('two enabled mods of one character are a conflict', () {
      expect(
        found([
          mod('Kay Red', 'kay'),
          mod('Ellen', 'ellen'),
          mod('Kay Blue', 'kay'),
          mod('Kay Green', 'kay', on: false),
          mod('Kay Gold', 'kay'),
        ]),
        [(ModConflictReason.character, 'kay', 'Kay Red + Kay Blue + Kay Gold')],
      );
    });

    test('single mode never has two on', () {
      expect(
        found([mod('Kay Red', 'kay'), mod('Kay Blue', 'kay')], multi: false),
        isEmpty,
      );
    });

    test('mods without a character do not count', () {
      expect(
        found([
          for (final id in [ModCategories.misc, ModCategories.unknown, '']) ...[
            mod('One $id', id),
            mod('Two $id', id),
          ],
        ]),
        isEmpty,
      );
    });
  });

  group('load priority', () {
    test('the same number is a conflict in both modes', () {
      final mods = [
        mod('Mint', 'mint', priorities: {99}),
        mod('Nanally', 'nanally', priorities: {100, 99}),
        mod('Zero', 'zero', priorities: {100}, on: false),
        mod('Map', ModCategories.misc, priorities: {99}),
        mod('Sakiri', 'sakiri'),
      ];

      for (final multi in [true, false]) {
        expect(found(mods, multi: multi), [
          (ModConflictReason.priority, '99', 'Mint + Nanally + Map'),
        ]);
      }
    });

    test('one pair can clash both ways', () {
      expect(
        found([
          mod('Red', 'mint', priorities: {99}),
          mod('Blue', 'mint', priorities: {99}),
        ]),
        [
          (ModConflictReason.character, 'mint', 'Red + Blue'),
          (ModConflictReason.priority, '99', 'Red + Blue'),
        ],
      );
    });

    test('comes from the names of the pak files', () async {
      final tmp = Directory.systemTemp.createTempSync('mod_conflicts_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      SharedPreferences.setMockInitialValues({});
      final library = p.join(tmp.path, 'library');
      for (final file in [
        'Numbered/Mint_99_P.pak',
        'Numbered/Mint_99_P.ucas',
        'Numbered/Mint_99_P.utoc',
        'Two/Body_007_p.PAK',
        'Two/sub/Arms_100_P.pak',
        'Plain/Skin_P.pak',
        'Odd/Skin_99999999999999999999_P.pak',
        'Text/Skin.pak',
        'Text/Skin_99_P.txt',
      ]) {
        File(p.join(library, file)).createSync(recursive: true);
      }
      final adapter = NteModsAdapter(
        NteModManager(
          library: NteModLibrary(library),
          installer: NteModInstaller(p.join(tmp.path, 'game')),
          config: ConfigService(
            await SharedPreferences.getInstance(),
            configDirectory: tmp.path,
          ),
        ),
      );

      expect(
        {for (final mod in adapter.listMods()) mod.name: mod.priorities},
        {
          'Numbered': {99},
          'Two': {7, 100},
          'Plain': isEmpty,
          'Odd': isEmpty,
          'Text': isEmpty,
        },
      );
    });
  });
}
