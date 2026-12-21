import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/services/config_service.dart';

void main() {
  late Directory tmp;
  late SharedPreferences prefs;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('xxmi_config_');
    prefs = await SharedPreferences.getInstance();
    config = ConfigService(prefs, configDirectory: tmp.path);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('endfield paths go under their own keys', () async {
    expect(await config.setXxmiPaths('endfield', '/lib', '/efmi/Mods'), isTrue);

    expect(prefs.getString('mods_path_endfield'), '/lib');
    expect(prefs.getString('save_mods_path_endfield'), '/efmi/Mods');
    expect(config.xxmiModsPathOf('endfield'), '/lib');
    expect(config.xxmiSaveModsPathOf('endfield'), '/efmi/Mods');
    expect(config.zzzModsPath, isNull);
    expect(config.wwModsPath, isNull);
  });

  test('current-game getters follow the selected game', () async {
    expect(await config.setXxmiPaths('zzz', '/zzz', '/zzz-links'), isTrue);
    expect(await config.setXxmiPaths('ww', '/ww', '/ww-links'), isTrue);
    expect(await config.setXxmiPaths('endfield', '/ef', '/ef-links'), isTrue);

    expect(await config.setCurrentGame('endfield'), isTrue);
    expect(config.modsPath, '/ef');
    expect(config.saveModsPath, '/ef-links');

    expect(await config.setCurrentGame('ww'), isTrue);
    expect(config.modsPath, '/ww');

    expect(await config.setCurrentGame('zzz'), isTrue);
    expect(config.modsPath, '/zzz');
  });

  test('active mods, favorites and tags stay per game', () async {
    expect(await config.setCurrentGame('endfield'), isTrue);
    expect(await config.addActiveMod('a'), isTrue);
    expect(await config.addFavoriteMod('f'), isTrue);
    expect(await config.setModCharacterTag('a', 'yvonne'), isTrue);

    expect(prefs.getStringList('active_mods_endfield'), ['a']);
    expect(prefs.getStringList('favorite_mods_endfield'), ['f']);
    expect(prefs.getString('mod_character_tags_endfield'), contains('yvonne'));
    expect(config.xxmiActiveModsOf('endfield'), ['a']);

    expect(await config.setCurrentGame('zzz'), isTrue);
    expect(config.activeMods, isEmpty);
    expect(config.favoriteMods, isEmpty);
    expect(config.modCharacterTags, isEmpty);
  });

  test('setting a path for the current game writes its own key', () async {
    expect(await config.setCurrentGame('endfield'), isTrue);
    expect(await config.setModsPath('/a'), isTrue);
    expect(await config.setSaveModsPath('/b'), isTrue);

    expect(prefs.getString('mods_path_endfield'), '/a');
    expect(prefs.getString('save_mods_path_endfield'), '/b');
    expect(config.zzzModsPath, isNull);
  });

  test('zzz keeps its unsuffixed keys', () async {
    expect(await config.setXxmiPaths('zzz', '/a', '/b'), isTrue);

    expect(prefs.getString('mods_path'), '/a');
    expect(prefs.getString('save_mods_path'), '/b');
  });

  test('non-xxmi keys are refused', () {
    expect(() => config.xxmiModsPathOf('nte'), throwsArgumentError);
    expect(() => config.xxmiActiveModsOf('sp'), throwsArgumentError);
    expect(() => config.setXxmiPaths('', '/a', '/b'), throwsArgumentError);
  });
}
