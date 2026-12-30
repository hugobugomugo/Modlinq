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
    Set<String> paks = const {},
  }) => ModInfo(
    id: name,
    name: name,
    characterId: character,
    isActive: on,
    numberedPaks: paks,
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
    test('the same number alone is no conflict', () {
      expect(
        found([
          mod('Mint', 'mint', paks: {'mint_99_p'}),
          mod('Zero', 'zero', paks: {'zero_99_p'}),
          mod('Map', ModCategories.misc, paks: {'map_99_p'}),
          mod('Sky', ModCategories.misc, paks: {'sky_99_p'}),
          mod('Loose', ModCategories.unknown, paks: {'loose_99_p'}),
          mod('Files', ModCategories.unknown, paks: {'files_99_p'}),
          mod('No Group', '', paks: {'none_99_p'}),
          mod('No Group 2', '', paks: {'none2_99_p'}),
        ]),
        isEmpty,
      );
    });

    test('counts for mods of one character', () {
      expect(
        found([
          mod('Red', 'mint', paks: {'red_99_p', 'red_100_p'}),
          mod('Blue', 'mint', paks: {'blue_99_p'}),
          mod('Gold', 'mint', paks: {'gold_100_p'}, on: false),
          mod('Pink', 'mint', paks: {'pink_7_p'}),
        ], multi: false),
        [(ModConflictReason.priority, '99', 'Red + Blue')],
      );
    });

    test('counts for mods with a pak of the same name', () {
      final mods = [
        mod('Old', 'mint', paks: {'skin_99_p', 'extra_99_p'}),
        mod('Other', 'zero', paks: {'other_99_p'}),
        mod('New', ModCategories.unknown, paks: {'skin_99_p', 'extra_99_p'}),
      ];

      for (final multi in [true, false]) {
        expect(found(mods, multi: multi), [
          (ModConflictReason.priority, '99', 'Old + New'),
        ]);
      }
    });

    test('is not listed again for mods a character conflict names', () {
      expect(
        found([
          mod('Red', 'mint', paks: {'skin_99_p'}),
          mod('Blue', 'mint', paks: {'skin_99_p'}),
          mod('Pink', 'mint'),
        ]),
        [(ModConflictReason.character, 'mint', 'Red + Blue + Pink')],
      );
    });

    test('a number no game could mean is none', () {
      const name = 'skin_99999999999999999999_p';
      expect(
        found([
          mod('Red', 'mint', paks: {name}),
          mod('Blue', 'mint', paks: {name}),
        ], multi: false),
        isEmpty,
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
        {for (final mod in adapter.listMods()) mod.name: mod.numberedPaks},
        {
          'Numbered': {'mint_99_p'},
          'Two': {'body_007_p', 'arms_100_p'},
          'Plain': isEmpty,
          'Text': isEmpty,
        },
      );
    });
  });
}
