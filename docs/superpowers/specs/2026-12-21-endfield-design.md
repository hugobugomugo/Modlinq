# Arknights: Endfield in Modlinq

## Intent

Mods for Arknights: Endfield on Linux (Heroic, Proton) should be
managed in Modlinq like ZZZ, WW, NTE, Deadlock and Silver Palace: pick the
game, point at the folders, import, enable and disable mods grouped by
operator, and install from GameBanana.

## Facts this rests on

- Mods load through EFMI, the XXMI package for Endfield on 3DMigoto. Same
  model as ZZMI/WWMI: each mod is a folder (ini, buffers, textures) inside
  `<XXMI>/EFMI/Mods`. F10 reloads.
- Game process `Endfield.exe` (Unity, forced to D3D11 by XXMI).
- Anti-Cheat Expert ships with the game. No official stance on mods, no
  confirmed bans from EFMI, tool authors warn of account penalties.
- GameBanana game 21842. Skins > Operators has one subcategory per
  operator (37 today, each with an icon). Other roots: Other/Misc, UI.

## Goals

- Endfield in the add-game list, with its own pack (operator roster icons).
- Library folder plus EFMI Mods folder, set in setup and in Settings.
- Import, enable (symlink into EFMI/Mods), disable, favorites, hide,
  character tags, persisted per game.
- Marketplace tab on GameBanana 21842; operator subcategory picks the
  operator automatically.
- A once-only anti-cheat warning before the first Endfield mod goes on.

## Non-goals

- No F10 auto-reload (ZZZ's runs through its own launcher; WW lacks it too).
- No folder auto-detection (ZZZ/WW have none).
- No EFMI install or update from Modlinq.

## Approaches

1. **Third XXMI game on the ZZZ/WW symlink backend (picked).** EFMI mods are
   the same shape as ZZMI/WWMI mods, and `ModManagerService` already links
   folders into an XXMI Mods folder. Cost: `ConfigService` picks XXMI keys
   with `isWutheringWaves ? ww : zzz`; that becomes a lookup by game key.
2. Pak backend like Silver Palace. Rejected: EFMI mods are folders, not paks.
3. A separate Endfield manager. Rejected: duplicates the symlink logic.

## Design

- `GameType.endfield`, key `endfield`, short label `EF`, display name
  `Arknights: Endfield`, `marketplaceGameId` 21842, caps `hasCharacters`.
- Config keys follow the WW pattern with suffix `_endfield`:
  `mods_path_endfield`, `save_mods_path_endfield`, `active_mods_endfield`,
  `favorite_mods_endfield`, `mod_character_tags_endfield`,
  `hidden_mods_endfield`, `persist_mod_settings_endfield`,
  `marketplace_installed_endfield`.
- `ConfigService`: the current-game XXMI getters and setters resolve their
  key from the current game (zzz, ww, endfield) instead of the WW boolean.
  Explicit `endfield*` accessors next to the `ww*` ones where callers need
  them (pack startup, uninstall, diagnostics, config import/export).
- `XxmiPathsForm` and the welcome screen's XXMI tab accept Endfield.
- Roster `endfield_characters.dart`: ids and display names match the
  GameBanana operator subcategory names, so `GameRoster.idForLabel` maps
  marketplace mods without a table.
- Pack `packs/endfield/characters_endfield/<id>.png`, icons taken from the
  GameBanana operator category icons, listed in `pack_contents.dart`.
- Anti-cheat notice: the Silver Palace dialog becomes per game (notice id,
  title, text per game); Endfield gets its own id so accepting one game's
  warning does not silence the other's.

## Left to the builder

- Exact wording of the Endfield warning, in the style of the SP one.
- Which shared files need an Endfield branch beyond those listed; the
  compiler's exhaustive switches over `GameType` show them.
