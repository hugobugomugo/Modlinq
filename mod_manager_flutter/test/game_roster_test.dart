import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/utils/game_roster.dart';
import 'package:modlinq/utils/endfield_characters.dart';
import 'package:modlinq/utils/mod_categories.dart';
import 'package:modlinq/utils/nte_characters.dart';
import 'package:modlinq/utils/ww_characters.dart';
import 'package:modlinq/utils/zzz_characters.dart';

void main() {
  group('roster separation', () {
    test('each game gets its own character list', () {
      expect(GameRoster.of(GameType.zzz).characterIds, zzzCharacters);
      expect(GameRoster.of(GameType.wutheringWaves).characterIds, wwCharacters);
      expect(GameRoster.of(GameType.nte).characterIds, nteCharacters);
    });

    test('no game shows another game\'s exclusive characters', () {
      final zzz = GameRoster.of(GameType.zzz).characterIds.toSet();
      final ww = GameRoster.of(GameType.wutheringWaves).characterIds.toSet();
      final nte = GameRoster.of(GameType.nte).characterIds.toSet();

      expect(zzz, isNot(contains('mint')), reason: 'mint is an NTE Esper');
      expect(nte, isNot(contains('miyabi')), reason: 'miyabi is a ZZZ agent');
      expect(ww, isNot(contains('sigrid')), reason: 'sigrid is a ZZZ agent');
      expect(nte, isNot(contains('yinlin')), reason: 'yinlin is a WW resonator');
    });

    test('each game uses its own pack folder', () {
      expect(
        GameRoster.of(GameType.zzz).iconPathFor('anby'),
        endsWith(p.join('packs', 'zzz', 'characters', 'anby.png')),
      );
      expect(
        GameRoster.of(GameType.wutheringWaves).iconPathFor('yinlin'),
        endsWith(p.join('packs', 'ww', 'characters_ww', 'yinlin.png')),
      );
      expect(
        GameRoster.of(GameType.nte).iconPathFor('mint'),
        endsWith(p.join('packs', 'nte', 'characters_nte', 'mint.png')),
      );
      expect(
        GameRoster.of(GameType.silverPalace).iconPathFor('red_rose'),
        endsWith(p.join('packs', 'sp', 'characters_sp', 'red_rose.png')),
      );
      expect(p.isAbsolute(GameRoster.of(GameType.zzz).iconPathFor('anby')), isTrue);
    });

    test('pack key is the game key', () {
      for (final game in GameType.values) {
        expect(GameRoster.of(game).packKey, game.key);
      }
    });

    test('display names resolve through the right game', () {
      expect(GameRoster.of(GameType.zzz).displayNameOf('lycaon'), 'Von Lycaon');
      expect(GameRoster.of(GameType.nte).displayNameOf('zero'), 'Esper Zero');
    });

    test('every game can assign to misc and unknown', () {
      for (final game in GameType.values) {
        final assignable = GameRoster.of(game).assignableIds;
        expect(assignable, contains(ModCategories.misc));
        expect(assignable, contains(ModCategories.unknown));
        expect(assignable.length, GameRoster.of(game).characterIds.length + 2);
      }
    });

    test('bucket labels are used instead of character lookups', () {
      final roster = GameRoster.of(GameType.zzz);

      expect(
        roster.labelFor(ModCategories.misc, miscLabel: 'Misc', unknownLabel: 'Unknown'),
        'Misc',
      );
      expect(
        roster.labelFor(ModCategories.unknown, miscLabel: 'Misc', unknownLabel: 'Unknown'),
        'Unknown',
      );
      expect(
        roster.labelFor('anby', miscLabel: 'Misc', unknownLabel: 'Unknown'),
        'Anby',
      );
    });
  });

  group('idInModName', () {
    test('the character named first is the one the mod changes', () {
      final roster = GameRoster.of(GameType.zzz);

      expect(roster.idInModName('Jane - Alice Cosplay'), 'jane');
      expect(roster.idsInModName('Jane - Alice Cosplay'), ['jane', 'alice']);
      expect(roster.idInModName('Soldier 0 Anby Weapon'), 'solder0anby');
      expect(roster.idInModName('Starlight Billy Jacket'), 'starlightbilly');
      expect(roster.idInModName('Anby and Billy'), 'anby');
    });

    test('short operator names only match as whole words', () {
      final roster = GameRoster.of(GameType.endfield);

      expect(roster.idInModName('Mega Menu Visible'), isNull);
      expect(roster.idInModName('Okay Outfit'), isNull);
      expect(roster.idInModName('Kay Outfit'), 'kay');
      expect(roster.idInModName('Si Summer Dress'), 'si');
    });

    test('names with spaces, underscores or camel case find the operator', () {
      final roster = GameRoster.of(GameType.endfield);

      expect(roster.idInModName('Zhuang Fangyi Ink'), 'zhuang_fangyi');
      expect(roster.idInModName('Last_Rite Maid'), 'last_rite');
      expect(roster.idInModName('ChenQianyu Cheongsam'), 'chen_qianyu');
      expect(roster.idInModName('Glow FX Decensor'), isNull);
    });

    test('zzz names glued together still find the agent', () {
      final roster = GameRoster.of(GameType.zzz);

      expect(roster.idInModName('YiXuan-yyzj-0.3-ZZZ2.1'), 'yixuan');
      expect(roster.idInModName('astrashiningeridu800'), 'astra');
      expect(roster.idInModName('Ju Fufu Tigerr!'), 'jufufu');
      expect(roster.idInModName('Remielle_OG Variant Seraphic Sin'), 'remielle');
    });
  });

  group('idForUploadLabel', () {
    test('knows the full names GameBanana files zzz mods under', () {
      final roster = GameRoster.of(GameType.zzz);

      for (final (label, id) in const [
        ('Jane Doe', 'jane'),
        ('Alice Thymefield', 'alice'),
        ('Luciana de Montefio', 'lucy'),
        ('Luciana', null),
        ('Yuzuha Ukinami', 'yuzuha'),
        ('Yanagi Tsukishiro', 'yanagi'),
        ("Sigrid de L'Azur", 'sigrid'),
        ('Character Skins', null),
        ('Other/Misc', null),
      ]) {
        expect(roster.idForUploadLabel(label), id, reason: label);
      }
    });
  });

  group('idForLabel', () {
    test('maps an endfield operator subcategory onto a roster id', () {
      final roster = GameRoster.of(GameType.endfield);

      expect(roster.characterIds, endfieldCharacters);
      expect(roster.characterIds, hasLength(37));
      expect(roster.idForLabel('Endministrator (F)'), 'endministrator_f');
      expect(roster.idForLabel('Endministrator (M)'), 'endministrator_m');
      expect(roster.idForLabel('Zhuang Fangyi'), 'zhuang_fangyi');
      expect(roster.idForLabel('Operators'), isNull);
      expect(roster.displayNameOf('chen_qianyu'), 'Chen Qianyu');
      expect(
        roster.iconPathFor('yvonne'),
        endsWith(p.join('packs', 'endfield', 'characters_endfield', 'yvonne.png')),
      );
    });

    test('maps a silver palace subcategory onto a roster id', () {
      final roster = GameRoster.of(GameType.silverPalace);
      expect(roster.idForLabel('Captain Kaboom'), 'captain_kaboom');
      expect(roster.idForLabel('Cynthia II'), 'cynthia_ii');
      expect(roster.displayNameOf('red_rose'), 'Red Rose');
    });

    test('maps a GameBanana subcategory onto a roster id', () {
      final roster = GameRoster.of(GameType.deadlock);

      expect(roster.idForLabel('Mina'), 'mina');
      expect(roster.idForLabel('Grey Talon'), 'grey_talon');
      expect(roster.idForLabel('Mo & Krill'), 'mo_krill');
    });

    test('ignores case, spacing and punctuation', () {
      final roster = GameRoster.of(GameType.deadlock);

      expect(roster.idForLabel('grey_talon'), 'grey_talon');
      expect(roster.idForLabel('  MO & KRILL '), 'mo_krill');
    });

    test('a label nobody on the roster answers to returns null', () {
      expect(GameRoster.of(GameType.deadlock).idForLabel('Gordon Freeman'), isNull);
      expect(GameRoster.of(GameType.deadlock).idForLabel(''), isNull);
    });

    test('works for the other games too, they share the mechanism', () {
      expect(GameRoster.of(GameType.nte).idForLabel('Mint'), 'mint');
      expect(GameRoster.of(GameType.nte).idForLabel('Esper Zero'), 'zero');
    });

    test('the NTE espers added after launch answer to their names', () {
      final roster = GameRoster.of(GameType.nte);

      expect(roster.idForLabel('Akane'), 'akane');
      expect(roster.idForLabel('Akane Rin'), 'akane');
      expect(roster.idForLabel('Blackbird'), 'blackbird');
      expect(roster.idForLabel('Black Bird'), 'blackbird');
      expect(roster.idForLabel('Elyms'), 'elyms');
      expect(roster.idForLabel('Nitsa'), 'nitsa');
      expect(roster.idForLabel('Zero (F)'), isNull);
    });
  });
}
