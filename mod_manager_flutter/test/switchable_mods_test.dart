import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/mod_manager_service.dart';
import 'package:modlinq/services/mod_profiles.dart';
import 'package:modlinq/services/switchable_mods.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late String links;
  late ProviderContainer container;
  late ConfigService config;
  late XxmiSwitchableMods mods;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('switchable_mods_');
    final library = p.join(tmp.path, 'library');
    links = p.join(tmp.path, 'efmi', 'Mods');
    for (final name in ['RabbitFX', 'Perlica', 'Rossi']) {
      Directory(p.join(library, name)).createSync(recursive: true);
    }
    Directory(links).createSync(recursive: true);

    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    await config.setXxmiPaths('endfield', library, links);
    expect(await config.setCurrentGame('endfield'), isTrue);

    container = ProviderContainer();
    mods = XxmiSwitchableMods(
      manager: ModManagerService(config, container),
      config: config,
      gameKey: 'endfield',
    );
  });

  tearDown(() {
    container.dispose();
    tmp.deleteSync(recursive: true);
  });

  Set<String> linked() => {
    for (final entry in Directory(links).listSync()) p.basename(entry.path),
  };

  test(
    'a new profile takes every link away and coming back restores them',
    () async {
      for (final name in ['RabbitFX', 'Perlica', 'Rossi']) {
        expect(await mods.setActive(name, true), isTrue);
      }
      final switcher = ModProfileSwitcher(
        config: config,
        gameKey: 'endfield',
        mods: mods,
      );

      final test = await switcher.switchTo(
        ModProfiles.initial().withNew('Test'),
        'Test',
      );
      expect(linked(), isEmpty);
      expect(config.activeMods, isEmpty);

      expect(await mods.setActive('RabbitFX', true), isTrue);
      expect(await mods.setActive('Perlica', true), isTrue);
      final back = await switcher.switchTo(test.profiles, 'Default');

      expect(linked(), {'RabbitFX', 'Perlica', 'Rossi'});
      expect(back.failed, isEmpty);
      expect(back.profiles.selections['Test'], ['Perlica', 'RabbitFX']);
    },
  );

  test('a real folder in the game that is no link is left alone', () async {
    Directory(p.join(links, 'Foreign')).createSync();

    expect(await mods.active(), isEmpty);
    expect(await mods.installed(), {'RabbitFX', 'Perlica', 'Rossi'});
  });

  test('refuses to work once another game is selected', () async {
    expect(await config.setCurrentGame('zzz'), isTrue);

    await expectLater(mods.active(), throwsStateError);
    await expectLater(mods.installed(), throwsStateError);
    expect(() => mods.setActive('Rossi', true), throwsStateError);
    expect(linked(), isEmpty);
  });
}
