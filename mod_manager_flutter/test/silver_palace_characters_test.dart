import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/utils/silver_palace_characters.dart';

void main() {
  group('roster', () {
    test('carries every character GameBanana files skins under', () {
      expect(silverPalaceCharacters.length, 20);
      expect(silverPalaceCharacters.length, silverPalaceCharactersData.length);
      expect(silverPalaceCharacters, contains('captain_kaboom'));
      expect(silverPalaceCharacters, contains('red_rose'));
    });

    test('display name falls back to the id', () {
      expect(getSilverPalaceCharacterDisplayName('cynthia_ii'), 'Cynthia II');
      expect(getSilverPalaceCharacterDisplayName('nobody'), 'nobody');
    });
  });

  group('detect', () {
    test('finds every roster member by display name', () {
      for (final character in silverPalaceCharactersData) {
        expect(
          detectSilverPalaceCharacter('${character.displayName} skin v2'),
          character.id,
          reason: character.displayName,
        );
      }
    });

    test('a three letter alias has to be a whole word', () {
      expect(detectSilverPalaceCharacter('half_alf_skin'), 'alf');
      expect(detectSilverPalaceCharacter('halfling_outfit'), isNull);
    });

    test('glued and pak-style names match', () {
      expect(detectSilverPalaceCharacter('RedRose_v2'), 'red_rose');
      expect(detectSilverPalaceCharacter('kaboom_hat'), 'captain_kaboom');
      expect(detectSilverPalaceCharacter('Munin_99_P'), 'munin');
      expect(detectSilverPalaceCharacter('MuninFree_9_P'), 'munin');
    });

    test('no match leaves the mod unassigned', () {
      expect(detectSilverPalaceCharacter('SP Graphics Tweaks'), isNull);
      expect(detectSilverPalaceCharacter(''), isNull);
    });
  });
}
