import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/game_module.dart';
import 'package:modlinq/games/silver_palace/silver_palace_module.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/services/config_service.dart';

void main() {
  late Directory tmp;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('sp_notice_');
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('anti-cheat notice shows once, only when enabling silver palace mods', () async {
    expect(needsAntiCheatNotice(GameType.silverPalace, true, config), isTrue);
    expect(needsAntiCheatNotice(GameType.silverPalace, false, config), isFalse);
    expect(needsAntiCheatNotice(GameType.nte, true, config), isFalse);

    expect(await config.setNoticeShown('sp_anticheat'), isTrue);

    expect(needsAntiCheatNotice(GameType.silverPalace, true, config), isFalse);
  });

  test('loader notice shows once, only on silver palace', () async {
    expect(needsLoaderNotice(GameType.silverPalace, config), isTrue);
    expect(needsLoaderNotice(GameType.nte, config), isFalse);
    expect(needsLoaderNotice(GameType.zzz, config), isFalse);

    expect(await config.setNoticeShown(loaderNoticeId), isTrue);

    expect(needsLoaderNotice(GameType.silverPalace, config), isFalse);
    expect(
      SilverPalaceModule().settingsKeys,
      contains('notice_shown_$loaderNoticeId'),
    );
  });

  test('loader notice names the patch since which injection is needed', () {
    expect(loaderNoticeText, contains('1.0.1.9'));
    expect(loaderNoticeText, contains('AntiCheatExpert'));
  });

  test('loader notice points to the everlight install', () {
    expect(loaderNoticeText, contains('1.0.1.9'));
    expect(loaderNoticeText, contains('Settings → Silver Palace'));
    expect(loaderNoticeText, contains('AntiCheatExpert'));
    expect(loaderNoticeText, isNot(contains('·')));
    expect(loaderNoticeId, isNot('sp_loader_1019'));
    expect(
      const SilverPalaceModule().settingsKeys,
      containsAll(['notice_shown_sp_loader_1019', 'notice_shown_$loaderNoticeId']),
    );
  });
}
