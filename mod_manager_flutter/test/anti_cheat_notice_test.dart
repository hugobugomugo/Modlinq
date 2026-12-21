import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/endfield/endfield_module.dart';
import 'package:modlinq/games/game_module.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/services/config_service.dart';

void main() {
  late Directory tmp;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('anti_cheat_notice_');
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('endfield warns once, only when enabling', () async {
    expect(needsAntiCheatNotice(GameType.endfield, true, config), isTrue);
    expect(needsAntiCheatNotice(GameType.endfield, false, config), isFalse);
    expect(needsAntiCheatNotice(GameType.zzz, true, config), isFalse);

    expect(await config.setNoticeShown('endfield_anticheat'), isTrue);

    expect(needsAntiCheatNotice(GameType.endfield, true, config), isFalse);
  });

  test("accepting one game's warning leaves the other's", () async {
    expect(await config.setNoticeShown('sp_anticheat'), isTrue);

    expect(needsAntiCheatNotice(GameType.endfield, true, config), isTrue);
    expect(needsAntiCheatNotice(GameType.silverPalace, true, config), isFalse);
  });

  test('the endfield warning names the game and its anti-cheat', () {
    final notice = GameRegistry.of(GameType.endfield).antiCheatNotice!;

    expect(notice.id, 'endfield_anticheat');
    expect(notice.title, contains('Arknights: Endfield'));
    expect(notice.text, contains('Anti-Cheat Expert'));
    expect('${notice.title}${notice.text}', isNot(contains('·')));
    expect(const EndfieldModule().settingsKeys, contains('notice_shown_endfield_anticheat'));
  });

  test('only the games that ship an anti-cheat warn', () {
    final warning = [
      for (final module in GameRegistry.modules)
        if (module.antiCheatNotice != null) module.key,
    ];

    expect(warning, ['sp', 'endfield']);
  });
}
