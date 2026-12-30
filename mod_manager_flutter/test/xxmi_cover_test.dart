import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/mod_manager_service.dart';
import 'package:modlinq/utils/path_helper.dart';

void main() {
  for (final game in const ['zzz', 'ww', 'endfield']) {
    test('$game reads and clears a cover where it was written', () async {
      final tmp = Directory.systemTemp.createTempSync('xxmi_cover_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      PathHelper.useAppDataPath(p.join(tmp.path, 'data'));
      SharedPreferences.setMockInitialValues({});
      final config = ConfigService(
        await SharedPreferences.getInstance(),
        configDirectory: tmp.path,
      );
      final library = p.join(tmp.path, 'library');
      File(p.join(library, 'Mod', 'a.ini'))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      final links = Directory(p.join(tmp.path, 'mi', 'Mods'))
        ..createSync(recursive: true);
      expect(await config.setCurrentGame(game), isTrue);
      expect(await config.setXxmiPaths(game, library, links.path), isTrue);

      await PathHelper.ensureModImagesDirectoryExists();
      final cover = File(p.join(PathHelper.getModImagesPath(), 'Mod.png'))
        ..writeAsBytesSync([1]);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final manager = ModManagerService(config, container);

      expect((await manager.getModsInfo()).single.imagePath, cover.path);
      expect(await manager.clearModImage('Mod'), isTrue);
      expect(cover.existsSync(), isFalse);
    });
  }
}
