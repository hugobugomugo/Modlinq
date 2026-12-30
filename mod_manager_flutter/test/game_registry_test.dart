import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/models/game_type.dart';

void main() {
  group('registry', () {
    test('covers every game the app knows', () {
      expect(
        GameRegistry.modules.map((m) => m.type).toSet(),
        GameType.values.toSet(),
      );
    });

    test('module keys stay the persisted config keys', () {
      for (final module in GameRegistry.modules) {
        expect(module.key, module.type.key);
      }
    });

    test('looks a module up by its key', () {
      expect(GameRegistry.byKey('nte')?.type, GameType.nte);
      expect(GameRegistry.byKey('deadlock')?.type, GameType.deadlock);
      expect(GameRegistry.byKey('sp')?.type, GameType.silverPalace);
      expect(GameRegistry.byKey('minecraft'), isNull);
    });

    test('every game has a label and a marketplace hub', () {
      for (final module in GameRegistry.modules) {
        expect(module.shortLabel, isNotEmpty);
        expect(module.displayName, isNotEmpty);
        expect(module.marketplaceGameId, greaterThan(0));
      }
    });
  });

  group('capabilities', () {
    test('character grids are for the gacha games only', () {
      expect(GameRegistry.of(GameType.zzz).caps.hasCharacters, isTrue);
      expect(GameRegistry.of(GameType.wutheringWaves).caps.hasCharacters, isTrue);
      expect(GameRegistry.of(GameType.nte).caps.hasCharacters, isFalse);
    });

    test('pak mods and the loader belong to nte', () {
      expect(GameRegistry.of(GameType.nte).caps.usesPakMods, isTrue);
      expect(GameRegistry.of(GameType.nte).caps.needsLoader, isTrue);
      expect(GameRegistry.of(GameType.zzz).caps.usesPakMods, isFalse);
      expect(GameRegistry.of(GameType.zzz).caps.needsLoader, isFalse);
    });

    test('deadlock copies archives and needs its gameinfo patched', () {
      final caps = GameRegistry.of(GameType.deadlock).caps;

      expect(caps.usesPakMods, isTrue);
      expect(caps.needsLoader, isTrue);
      expect(caps.hasCharacters, isFalse);
    });

    test('silver palace copies paks and needs no loader', () {
      final caps = GameRegistry.of(GameType.silverPalace).caps;

      expect(caps.usesPakMods, isTrue);
      expect(caps.needsLoader, isFalse);
      expect(caps.hasCharacters, isFalse);
      expect(caps.hasF10Reload, isFalse);
      expect(GameType.silverPalace.key, 'sp');
      expect(GameTypeX.fromKey('sp'), GameType.silverPalace);
      expect(GameType.silverPalace.shortLabel, 'SP');
      expect(GameType.silverPalace.displayName, 'Silver Palace');
    });

    test('endfield is an xxmi game grouped by operator', () {
      final module = GameRegistry.of(GameType.endfield);

      expect(GameType.endfield.key, 'endfield');
      expect(GameTypeX.fromKey('endfield'), GameType.endfield);
      expect(GameRegistry.byKey('endfield')?.type, GameType.endfield);
      expect(module.shortLabel, 'EF');
      expect(module.displayName, 'Arknights: Endfield');
      expect(module.marketplaceGameId, 21842);
      expect(module.caps.hasCharacters, isTrue);
      expect(module.caps.usesPakMods, isFalse);
      expect(module.caps.needsLoader, isFalse);
      expect(module.caps.hasF10Reload, isFalse);
      expect(module.processNames, ['Endfield.exe']);
    });

    test('endfield removal covers its own keys only', () {
      final module = GameRegistry.of(GameType.endfield);

      expect(module.settingsKeys, containsAll(['save_mods_path_endfield', 'active_mods_endfield',
          'hidden_mods_endfield', 'persist_mod_settings_endfield']));
      expect(module.libraryKeys, ['mods_path_endfield', 'mod_character_tags_endfield',
          'favorite_mods_endfield', 'marketplace_installed_endfield',
          'marketplace_installed_at_endfield', 'marketplace_updates_endfield', 'mod_profiles_endfield']);
      for (final key in [...module.settingsKeys, ...module.libraryKeys]) {
        expect(key, contains('endfield'), reason: '$key belongs to another game');
      }
    });

    test('f10 reload is zzz only', () {
      expect(GameRegistry.of(GameType.zzz).caps.hasF10Reload, isTrue);
      expect(GameRegistry.of(GameType.wutheringWaves).caps.hasF10Reload, isFalse);
      expect(GameRegistry.of(GameType.nte).caps.hasF10Reload, isFalse);
      expect(GameRegistry.of(GameType.deadlock).caps.hasF10Reload, isFalse);
    });

    test('the game type getters read through to the module', () {
      expect(GameType.nte.displayName, 'Neverness to Everness');
      expect(GameType.zzz.shortLabel, 'ZZZ');
      expect(GameType.nte.hasCharacters, isFalse);
      expect(GameType.nte.usesPakMods, isTrue);
    });
  });

  group('marketplace', () {
    test('each game points at its own gamebanana hub', () {
      expect(GameRegistry.of(GameType.zzz).marketplaceGameId, 19567);
      expect(GameRegistry.of(GameType.wutheringWaves).marketplaceGameId, 20357);
      expect(GameRegistry.of(GameType.nte).marketplaceGameId, 23012);
      expect(GameRegistry.of(GameType.deadlock).marketplaceGameId, 20948);
      expect(GameRegistry.of(GameType.silverPalace).marketplaceGameId, 24145);
    });

    test('hub and search urls carry the game id', () {
      final module = GameRegistry.of(GameType.nte);

      expect(module.marketplaceUrl, 'https://gamebanana.com/games/23012');
      expect(
        module.marketplaceSearchUrl('neon skin'),
        'https://gamebanana.com/search?_type=Mods&game=23012&query=neon%20skin',
      );
    });
  });
}
