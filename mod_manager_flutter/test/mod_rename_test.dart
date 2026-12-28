import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/mod_manager_service.dart';
import 'package:modlinq/utils/path_helper.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// What belongs to a linked mod has to follow it to its new name.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final game in const ['zzz', 'ww']) {
    group(game, () {
      late Directory tmp;
      late ConfigService config;
      late ModManagerService manager;

      File ini(String name) => File(p.join(tmp.path, 'library', name, 'a.ini'));
      File cover(String name) =>
          File(p.join(PathHelper.getModImagesPath(game: game), '$name.png'));
      File userIni() => File(p.join(tmp.path, 'mi', 'd3dx_user.ini'));

      setUp(() async {
        tmp = Directory.systemTemp.createTempSync('mod_rename_');
        PathHelper.useAppDataPath(p.join(tmp.path, 'data'));
        SharedPreferences.setMockInitialValues({});
        config = ConfigService(
          await SharedPreferences.getInstance(),
          configDirectory: tmp.path,
        );
        final library = p.join(tmp.path, 'library');
        final links = p.join(tmp.path, 'mi', 'Mods');
        expect(await config.setXxmiPaths(game, library, links), isTrue);
        expect(await config.setCurrentGame(game), isTrue);
        final container = ProviderContainer();
        addTearDown(container.dispose);
        manager = ModManagerService(config, container);
        ini('Old')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('[Constants]\nglobal persist \$swap = 0\n');
      });

      tearDown(() {
        PathHelper.resetCache();
        tmp.deleteSync(recursive: true);
      });

      test('cover and hidden flag follow a rename', () async {
        cover('Old')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('picture');
        expect(await config.setModHidden(game, 'Old', true), isTrue);

        expect(await manager.renameMod('Old', 'New'), isTrue);

        expect(cover('New').readAsStringSync(), 'picture');
        expect(cover('Old').existsSync(), isFalse);
        expect(config.hiddenMods(game), ['New']);
      });

      test('saved ini values follow a rename and still apply', () async {
        expect(await config.setPersistModSettings(true), isTrue);
        await config.saveModPersistStates({
          'Old': {r'$\mods\old\a.ini\swap': '3'},
        });

        expect(await manager.renameMod('Old', 'New'), isTrue);

        expect(config.getModPersistState('Old'), isNull);
        expect(config.getModPersistState('New'), {
          r'$\mods\new\a.ini\swap': '3',
        });
        expect(await manager.activateMod('New'), isTrue);
        expect(ini('New').readAsStringSync(), contains(r'$swap = 3'));
      });

      test('a mod that is on keeps the values it has in the game', () async {
        expect(await manager.activateMod('Old'), isTrue);
        userIni().writeAsStringSync(
          '[Constants]\n\$\\mods\\old\\a.ini\\swap = 2\n'
          '\$\\mods\\other\\a.ini\\swap = 1\n',
        );

        expect(await manager.renameMod('Old', 'New'), isTrue);

        expect(await manager.isModActive('New'), isTrue);
        expect(ini('New').readAsStringSync(), contains(r'$swap = 2'));
        expect(userIni().readAsStringSync(), isNot(contains(r'\old\')));
        expect(userIni().readAsStringSync(), contains(r'\other\'));
      });
    });
  }
}
