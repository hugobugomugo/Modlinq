import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
}
