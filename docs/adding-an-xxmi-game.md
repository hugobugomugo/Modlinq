# Add an XXMI game, step by step

This guide adds **Genshin Impact** (XXMI calls it GIMI) as the example. Every game that XXMI loads mods for works the same way: a mod is a folder with an `.ini`, and Modlinq links it into the game's `Mods` folder.

All paths are below `mod_manager_flutter/`. Arknights: Endfield is the newest XXMI game in the code, so copy from it whenever something is unclear.

## Before you start

You need four facts about the game:

| Fact | Genshin Impact | Where to find it |
|:---|:---|:---|
| Key | `gi` | you choose it: short, lowercase, **never changed again**, because it names the saved settings |
| XXMI folder | `gimi` | the folder name inside XXMI Launcher, lowercase |
| GameBanana id | `8552` | the number in `gamebanana.com/games/8552` |
| Program name | `GenshinImpact.exe` | the game's `.exe`, tells Modlinq that the game is running |

Then get the code running once, see [Build from source](../README.md#build-from-source).

## 1. Name the game

`lib/models/game_type.dart`: add the game in three places.

```dart
enum GameType { zzz, wutheringWaves, nte, deadlock, silverPalace, endfield, genshin }

// in `key`
GameType.genshin => 'gi',

// in `fromKey`
'gi' => GameType.genshin,
```

Run `flutter analyze` now. It lists four places that have to know every game. Steps 2, 5 and 6 fill them in.

## 2. List the characters

Create `lib/utils/genshin_characters.dart`:

```dart
import 'zzz_characters.dart';

const List<CharacterData> genshinCharactersData = [
  CharacterData(id: 'hu_tao', displayName: 'Hu Tao', assetName: 'hu_tao'),
  CharacterData(id: 'raiden', displayName: 'Raiden Shogun', assetName: 'raiden'),
];

final List<String> genshinCharacters = [
  for (final character in genshinCharactersData) character.id,
];

String getGenshinCharacterDisplayName(String id) {
  for (final character in genshinCharactersData) {
    if (character.id == id) return character.displayName;
  }
  return id;
}

/// Other names, lowercase: full names, nicknames, spellings seen in mod names.
const Map<String, List<String>> genshinCharacterAliases = {
  'hu_tao': ['hu tao', 'hutao'],
  'raiden': ['raiden shogun', 'raiden', 'ei'],
};
```

Tags depend on this list. GameBanana files each mod under a character, and Modlinq looks that name up here, so every GameBanana category name must match a display name or an alias.

Then add the game to `GameRoster.of` in `lib/utils/game_roster.dart`:

```dart
GameType.genshin => GameRoster(
  characterIds: genshinCharacters,
  packKey: 'gi',
  assetFolder: 'characters_gi',
  displayNameOf: getGenshinCharacterDisplayName,
  aliases: genshinCharacterAliases,
),
```

## 3. Write the module

Copy the folder `lib/games/endfield/` to `lib/games/genshin/`, rename both files and both classes, then change these values in `genshin_module.dart`:

| Member | Value |
|:---|:---|
| `type` | `GameType.genshin` |
| `shortLabel` | `'GI'` |
| `displayName`, `sidebarName` | `'Genshin Impact'`, `'Genshin'` |
| `marketplaceGameId` | `8552` |
| `marketplaceCharactersId` | `18140`, the number at the end of `gamebanana.com/mods/cats/18140`, the category that lists the characters |
| `processNames` | `const ['GenshinImpact.exe']` |
| `settingsKeys`, `libraryKeys` | the same names, ending in `_gi` instead of `_endfield` |
| `antiCheatNotice` | a warning with an id of its own, or delete it together with its `notice_shown_…` key |

In `genshin_settings_page.dart` change the key check to `'gi'`.

Add the module to the list in `lib/games/game_registry.dart`:

```dart
GenshinModule(),
```

> [!IMPORTANT]
> `settingsKeys` and `libraryKeys` decide what is deleted when somebody removes the game. A key that still ends in `_endfield` deletes Endfield's settings.

## 4. Add the pack

Put one square PNG per character into `packs/gi/characters_gi/`, named after its id: `hu_tao.png`, `raiden.png`. Endfield's are 40 x 40. A missing icon is no problem, the app shows the first letters instead.

Then `lib/packs/pack_contents.dart`:

```dart
// in packFolders
'gi': ['characters_gi'],

// in packKeys, at the end
const List<String> packKeys = ['zzz', 'ww', 'nte', 'deadlock', 'sp', 'endfield', 'gi'];
```

## 5. Tell the app that it is an XXMI game

The analyzer does **not** notice when one of the first five is missing, so tick them off:

- [ ] `lib/services/config_service.dart`: add `'gi'` to `xxmiGames`
- [ ] `lib/services/xxmi_mods_detection.dart`: add `'gi': 'gimi'` to `_subfolders`, so "Detect automatically" finds the folder
- [ ] `lib/packs/pack_startup.dart`: `'endfield' || 'gi' =>` in both lists
- [ ] `lib/services/uninstall_wiring.dart`: add the game to `_gameLabels`
- [ ] `lib/services/diagnostics_report.dart`: add the game to `_symlinkGames`
- [ ] `lib/integrity/file_scan.dart`: add `GameType.genshin` to the games with `ModLayout.links`

## 6. Add it to the first start

`lib/screens/welcome_screen.dart` asks for the folders. Search for `_ef` and repeat what Endfield has with `_gi`: two text controllers, their `dispose`, the save block, `_isConfigured` and the `_migotoFields` line.

The Windows installer asks which games to fetch. In `windows_installer/setup.iss` (next to `mod_manager_flutter/`), add `GamesPage.Add('Genshin Impact');` at the end, `6: Result := 'gi';` in `GameKey`, and raise the loop in `WriteSelectedGames` to `0 to 6`.

## 7. Test it

Two test files list the games by hand. Add `'gi'` to the expected lists in `test/game_rail_test.dart`, and `'gi': ['mods_path_gi', 'save_mods_path_gi'],` to the map in `test/game_settings_pages_test.dart`. A game with an `antiCheatNotice` also goes into `test/anti_cheat_notice_test.dart`. In `test/game_roster_test.dart`, add a few GameBanana names and the character each one should give.

```bash
flutter analyze
flutter test
```

Then build the app together with its packs and start it:

```bash
flutter build linux --release
dart run tool/build_packs.dart --out build/linux/x64/release/bundle/packs
./build/linux/x64/release/bundle/modlinq
```

Click **Add game** in the sidebar and check with the real game:

1. **Detect automatically** in the game's settings finds the folder.
2. A mod installed from the marketplace gets the right character.
3. Switching it on shows it in the game, switching it off removes it.

## 8. Open a pull request

Add the game to both tables in the [README](../README.md): ✅ for what you saw working in the real game, 🧪 for the rest.
