import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/wuwa_module.dart';
import 'package:modlinq/games/zzz_module.dart';
import 'package:modlinq/services/config_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('per_game_config_');
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('values for one game never show up under another', () async {
    expect(await config.setGamePathOf('sp', '/games/sp'), isTrue);
    expect(await config.setEnabledModsOf('sp', ['a', 'b']), isTrue);
    expect(await config.setFavoriteModsOf('sp', ['a']), isTrue);
    expect(await config.setModCategoryOf('sp', 'a', 'munin'), isTrue);

    expect(config.gamePathOf('sp'), '/games/sp');
    expect(config.enabledModsOf('sp'), ['a', 'b']);
    expect(config.favoriteModsOf('sp'), ['a']);
    expect(config.modCategoriesOf('sp'), {'a': 'munin'});

    expect(config.gamePathOf('xx'), isNull);
    expect(config.enabledModsOf('xx'), isEmpty);
    expect(config.modCategoriesOf('xx'), isEmpty);
  });

  test('uses the key names NTE and Deadlock already store under', () async {
    await config.setNteGamePath('/games/nte');
    expect(config.gamePathOf('nte'), '/games/nte');
  });

  test('clearing a category removes the entry', () async {
    await config.setModCategoryOf('sp', 'a', 'munin');
    await config.setModCategoryOf('sp', 'a', null);
    expect(config.modCategoriesOf('sp'), isEmpty);
  });

  test('a corrupt category map reads as empty', () async {
    SharedPreferences.setMockInitialValues({'mod_categories_sp': '{broken'});
    final fresh = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    expect(fresh.modCategoriesOf('sp'), isEmpty);
  });

  test('notices are remembered by id', () async {
    expect(config.noticeShown('sp_anticheat'), isFalse);
    expect(await config.setNoticeShown('sp_anticheat'), isTrue);
    expect(config.noticeShown('sp_anticheat'), isTrue);
  });

  test("absent persist keys keep today's behaviour", () {
    expect(config.persistModSettings, isTrue);
    expect(config.persistModSettingsOf('zzz'), isTrue);
    expect(config.persistModSettingsOf('ww'), isTrue);
    expect(config.effectivePersistModSettings('zzz'), isTrue);
    expect(config.effectivePersistModSettings('ww'), isTrue);
  });

  test('the global persist switch off disables both games', () async {
    expect(await config.setPersistModSettings(false), isTrue);

    expect(config.effectivePersistModSettings('zzz'), isFalse);
    expect(config.effectivePersistModSettings('ww'), isFalse);
    expect(config.persistModSettingsOf('zzz'), isTrue);
    expect(config.persistModSettingsOf('ww'), isTrue);
  });

  test('a game persist toggle off disables only that game', () async {
    expect(await config.setPersistModSettingsOf('ww', false), isTrue);

    expect(config.effectivePersistModSettings('ww'), isFalse);
    expect(config.effectivePersistModSettings('zzz'), isTrue);
    expect(config.persistModSettings, isTrue);
    expect(config.debugSnapshot()['persist_mod_settings_ww'], isFalse);
  });

  test('removing zzz or ww clears its persist toggle', () {
    expect(const ZzzModule().settingsKeys, contains('persist_mod_settings_zzz'));
    expect(const WuwaModule().settingsKeys, contains('persist_mod_settings_ww'));
  });

  test('an empty or odd game key is refused', () {
    expect(() => config.gamePathOf(''), throwsArgumentError);
    expect(() => config.enabledModsOf('S P'), throwsArgumentError);
    expect(() => config.noticeShown(''), throwsArgumentError);
  });
}
